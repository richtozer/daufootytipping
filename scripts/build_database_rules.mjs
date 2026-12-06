#!/usr/bin/env node
// Generates the Realtime Database rules from their template and guards the file Firebase deploys.
//
//   config/database.rules.r2.template.json  the rules, with {{MACRO}} placeholders
//   config/generated/database.rules.r2.json the generated rules
//   database.rules.json                     what `firebase deploy --only database` ships (firebase.json)
//
// An administrator is the validated private role: `TipperPrivate[AuthIndex[uid]].tipperRole` is
// `admin` and that record's `authuid` is the uid. The functions decide it the same way
// (functions_dart/lib/identity/admin_gate.dart).
//
// Modes:
//   (none)           write the generated rules
//   --check          exit 1 if the generated rules are stale
//   --check-deploy   exit 1 unless database.rules.json is byte-identical to the generated rules
//   --install-rules  copy the generated rules over database.rules.json
//   --record --project <id>  append the deployment to config/deployments/allowlist-deployments.jsonl
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { appendFileSync, existsSync, mkdirSync, readFileSync, realpathSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = resolve(here, "..");

export const PATHS = {
  template: resolve(repoRoot, "config/database.rules.r2.template.json"),
  generated: resolve(repoRoot, "config/generated/database.rules.r2.json"),
  firebaseJson: resolve(repoRoot, "firebase.json"),
  // The name is historical: the log began when the rules were generated from an admin allowlist.
  deployLog: resolve(repoRoot, "config/deployments/allowlist-deployments.jsonl"),
};

export const SIGNED_IN_EXPR =
  "(auth != null && auth.token.firebase.sign_in_provider !== 'anonymous')";

const CALLER = "root.child('AuthIndex').child(auth.uid).val()";
const VALID_CALLER =
  `(${SIGNED_IN_EXPR} && root.child('AuthIndex').child(auth.uid).exists() && ` +
  `root.child('TipperPrivate').child(${CALLER}).child('authuid').val() === auth.uid)`;
const KICKOFF = "root.child('DAUCompsGames').child($comp).child($game).child('DateUtcEpochMs').val()";
const GRACE = "root.child('AppConfig').child('tipGracePeriodSeconds')";
// Keep in step with maxTipGracePeriodSeconds in packages/dau_shared/lib/services/tipping_policy.dart.
const MAX_GRACE_SECONDS = 900;
const MACROS = {
  SIGNED_IN: SIGNED_IN_EXPR,
  CALLER,
  VALID_CALLER,
  // The caller's tipper, validated both ways: AuthIndex[uid] names a record whose authuid is the uid.
  IS_OWNER: `(${VALID_CALLER} && ${CALLER} === $tipperId)`,
  IS_ADMIN: `(${VALID_CALLER} && root.child('TipperPrivate').child(${CALLER}).child('tipperRole').val() === 'admin')`,
  // Kickoff as a number of milliseconds; a missing or non-numeric one makes every comparison fail closed.
  KICKOFF,
  VALID_KICKOFF: "root.child('DAUCompsGames').child($comp).child($game).child('DateUtcEpochMs').isNumber()",
  TIP_DEADLINE: `(${KICKOFF} + ((${GRACE}.isNumber() && ${GRACE}.val() >= 0 && ${GRACE}.val() <= ${MAX_GRACE_SECONDS} && ${GRACE}.val() % 1 === 0) ? ${GRACE}.val() : 120) * 1000)`,
  OFFICIAL_SCORE:
    "root.child('DAUCompsGames').child($comp).child($game).child('HomeTeamScore').exists() && " +
    "root.child('DAUCompsGames').child($comp).child($game).child('AwayTeamScore').exists()",
};

/**
 * The rules, from the template text. A missing index entry, a record naming someone else or a
 * missing record grants nothing; every lookup is guarded with `exists()` so that no outcome depends
 * on a rule error.
 */
export function buildRules(templateText = readFileSync(PATHS.template, "utf8")) {
  const asJsonFragment = (text) => JSON.stringify(text).slice(1, -1);
  let text = templateText;
  for (const [name, expression] of Object.entries(MACROS)) {
    text = text.replaceAll(`{{${name}}}`, asJsonFragment(expression));
  }
  if (text.includes("{{")) throw new Error("Unresolved placeholder left in the rules template");
  return JSON.parse(text);
}

export function renderRulesFile(templateText) {
  return `${JSON.stringify(buildRules(templateText), null, 2)}\n`;
}

/** The rules file Firebase deploys, per firebase.json. */
export function deployedRulesPath() {
  const config = JSON.parse(readFileSync(PATHS.firebaseJson, "utf8"));
  const rules = config.database?.rules;
  if (typeof rules !== "string") throw new Error("firebase.json has no database.rules entry");
  return resolve(repoRoot, rules);
}

const sha256 = (text) => createHash("sha256").update(text).digest("hex");

function git(...args) {
  try {
    return execFileSync("git", args, { cwd: repoRoot, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).trim();
  } catch {
    return "";
  }
}

function main() {
  const args = process.argv.slice(2);
  const projectAt = args.indexOf("--project");
  const project = projectAt === -1 ? null : args[projectAt + 1];
  if (projectAt !== -1 && (!project || project.startsWith("--"))) throw new Error("--project needs a project id");
  const flags = new Set(projectAt === -1 ? args : args.filter((_, i) => i !== projectAt && i !== projectAt + 1));
  const known = ["--check", "--check-deploy", "--install-rules", "--record"];
  const unknown = [...flags].filter((flag) => !known.includes(flag));
  if (unknown.length > 0) throw new Error(`Unknown argument(s): ${unknown.join(" ")}`);
  if (project !== null && !flags.has("--record")) throw new Error("--project goes only with --record");

  const expected = renderRulesFile(readFileSync(PATHS.template, "utf8"));

  if (flags.has("--check-deploy")) {
    const target = deployedRulesPath();
    const actual = existsSync(target) ? readFileSync(target, "utf8") : null;
    if (actual !== expected) {
      throw new Error(
        `${target} is not the generated rules, so \`firebase deploy --only database\` would ship something else. Run: node scripts/build_database_rules.mjs --install-rules`,
      );
    }
    console.log(`database rules check passed: rules sha256 ${sha256(expected).slice(0, 12)}`);
    return;
  }

  if (flags.has("--install-rules")) {
    const target = deployedRulesPath();
    writeFileSync(target, expected);
    console.log(`installed the rules at ${target}`);
    return;
  }

  if (flags.has("--record")) {
    // The project the deploy was aimed at, never a default: they can differ.
    if (project === null) throw new Error("--record needs --project <id>, the project that was deployed to");
    const entry = {
      at: new Date().toISOString(),
      kind: "rules",
      variant: "r2",
      project,
      commit: git("rev-parse", "HEAD") || null,
      branch: git("rev-parse", "--abbrev-ref", "HEAD") || null,
      dirty: git("status", "--porcelain") !== "",
      rulesSha256: sha256(expected),
    };
    mkdirSync(dirname(PATHS.deployLog), { recursive: true });
    appendFileSync(PATHS.deployLog, `${JSON.stringify(entry)}\n`);
    console.log(`recorded the rules deployment in ${PATHS.deployLog}`);
    return;
  }

  const current = existsSync(PATHS.generated) ? readFileSync(PATHS.generated, "utf8") : null;
  if (flags.has("--check")) {
    if (current !== expected) {
      console.error(`STALE: ${PATHS.generated} does not match ${PATHS.template}`);
      process.exit(1);
    }
    console.log("generated rules are up to date");
    return;
  }
  mkdirSync(dirname(PATHS.generated), { recursive: true });
  writeFileSync(PATHS.generated, expected);
  console.log(`wrote ${PATHS.generated}`);
}

// Compare real paths: invoked through a symlink, argv[1] and import.meta.url differ
// textually, and silently doing nothing (exit 0) would let the deploy guard pass.
function isEntryPoint() {
  if (!process.argv[1]) return false;
  try {
    return import.meta.url === pathToFileURL(realpathSync(process.argv[1])).href;
  } catch {
    return false;
  }
}

if (isEntryPoint()) {
  try {
    main();
  } catch (error) {
    console.error(`ERROR: ${error.message}`);
    process.exit(1);
  }
}
