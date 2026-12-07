import assert from "node:assert/strict";
import test from "node:test";
import {reminderRecipientName} from "./reminder_recipients";

const tipper = {
  name: "Pat",
  photoURL: "https://example.com/pat.png",
  compsParticipatedIn: ["comp-1"],
};

test("the reminder greets a tipper by name", () => {
  assert.equal(reminderRecipientName({pat: tipper}, "pat"), "Pat");
});

test("a tipper with no record or no name is greeted by id", () => {
  assert.equal(reminderRecipientName({pat: tipper}, "other"), "other");
  assert.equal(reminderRecipientName({pat: {}}, "pat"), "pat");
  assert.equal(reminderRecipientName({pat: {name: ""}}, "pat"), "pat");
  assert.equal(reminderRecipientName({pat: {name: 7}}, "pat"), "pat");
  assert.equal(reminderRecipientName({pat: "not a record"}, "pat"), "pat");
});

test("an empty or missing /AllTippers does not stop the reminders", () => {
  assert.equal(reminderRecipientName(null, "pat"), "pat");
  assert.equal(reminderRecipientName(undefined, "pat"), "pat");
});
