# DAU Footy Tipping

A social NRL and AFL footy tipping competition where tippers submit game predictions each round and compete on round and season leaderboards.

## Language

**Tip**:
A tipper's chosen outcome for a single game in a competition, submitted before the **Tipping deadline** (or later via **God Mode**).
_Avoid_: Pick, prediction, vote

**Default tip**:
The automatic outcome applied to a game once **Kickoff** passes with no submitted **Tip**; a tipper may still overwrite it with an explicit **Tip** before the **Tipping deadline**.
_Avoid_: Fallback tip, auto-tip

**Kickoff**:
A game's scheduled start time, when pre-game ladder ranks give way to live or official match scores.
_Avoid_: Game start, start time

**Tipping deadline**:
The cut-off after which regular tippers can no longer submit or change a **Tip**: **Kickoff** plus the administrator-configured grace period, evaluated against server time.
_Avoid_: Lockout, close time

**God Mode**:
An administrator acting on behalf of another tipper, permitted to submit or change a **Tip** after the **Tipping deadline** following explicit confirmation.
_Avoid_: Admin override, impersonation mode

**Unconfirmed tip**:
A submitted **Tip** whose server acknowledgement did not arrive in time and is recorded on the device until it is confirmed, rejected, or found missing after reconnecting.
_Avoid_: Offline tip, pending write
