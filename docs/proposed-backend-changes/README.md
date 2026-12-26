# Proposed backend changes awaiting the owner

The backend is the owner's, so changes found while testing the frontend
wait here as patches rather than going in directly. Each applies to the
branch as it stands:

```bash
git apply docs/proposed-backend-changes/download-limit-wording.patch
```

- `download-limit-wording.patch` (`backend/src/lichess/client.rs`,
  `backend/src/backend_app.rs`, `backend/tests/appload_router.rs`): when
  every game download the account may run is in use, History says "This
  account runs as many game downloads as Lichess allows. Try again
  shortly." in place of "Lichess runs two game downloads at a time per
  account, and two are running. Try again shortly." Since lila 199482d8
  (2026-12-22) an account runs three at a time, eight if verified, counted
  by the account alone. The backend knows the refusal by its start, "Please
  only run ", so it already catches it at any count; only the text was
  wrong, and the new one names no count, so a later change at Lichess
  leaves it true. It is shorter too (78 characters for 94). The patch
  brings the comments that describe lila's old limits up to date, and the
  router scenario that pinned the old text's start reads the new one, with
  lila's current body ("Please only run 3 request(s) at a time"). With it,
  `cargo test --features transport,test-endpoint` passes (658 library
  tests and the router harness), plain `cargo test` passes 532, and clippy
  with `-D warnings` is clean both ways (round 354).
