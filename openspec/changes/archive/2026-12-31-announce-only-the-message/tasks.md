## 1. Speaking only the message

- [x] 1.1 Tests in `tests/test_announce_hook.py`: with `MURMLY_ANNOUNCE_CONTEXT`
      unset or `0` only the message frame is sent; with `1` the context frame comes
      first; with `1` and an empty context no context frame is sent.
- [x] 1.2 End-to-end tests against a fake daemon socket, for a Claude Code row and a
      Copilot row: the only speak frame is the message and none names the agent, the
      project directory or the branch.
- [x] 1.3 In `hooks/murmly-announce.py`, send the context frame only when
      `MURMLY_ANNOUNCE_CONTEXT` is `1` and the context is not empty. Leave the log
      line as it is.

## 2. Documenting it

- [x] 2.1 Update the hook's docstring, `manual/announcements.md` and the note in
      `setup.sh` so none claims the agent, project or branch is spoken by default,
      and document `MURMLY_ANNOUNCE_CONTEXT`.

## 3. Finishing

- [x] 3.1 Run the announcement hook tests, the setup tests and the full suite.
