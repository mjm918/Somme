# Somme's copy of turso 0.8.3

A copy of the `turso` crate (MIT) from crates.io. Only `src/sync.rs` differs,
and `Cargo.toml` by what that needs.

**Why:** the sync worker sends one HTTP request at a time, and stock turso
gives a request no time limit. After the computer moved to another network, or
slept, the worker reused a connection that was no longer there and waited on
it for as long as the system kept it, often hours. Nothing synced meanwhile,
and it ended with "http request failed: client error (SendRequest)".

**What changed:**

- `Builder::with_answer_timeout`: how long a request may go without progress
  (30 s unless set). Sending a big body gets more time.
- 10 s to connect, and TCP keepalive.
- After a request fails, or after 75 s with none, the next one opens a new
  connection. The gap is measured by the clock on the wall, as the usual timer
  stands still while a Mac sleeps.
- On a phone the system checks the server's certificate. Stock turso reads the
  computer's list of trusted ones, which a phone does not hand out, and stops.

**To drop this copy:** once turso itself limits its sync requests and works on
phones, delete this
folder and the `[patch.crates-io]` entry in the root `Cargo.toml`.
Checked: 0.8.3 and turso's main branch on 2026-12-22 do not.
