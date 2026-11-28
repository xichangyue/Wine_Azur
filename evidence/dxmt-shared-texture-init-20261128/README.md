# DXMT shared texture initialization candidate — 2026-11-28

- Previous PR #251 candidate: event ordering passed; shared-texture initialization failed.
- Minimal combined build `d487b46`: rendering, event ordering, shared-texture
  initialization, normal Wine shutdown, and official launcher visibility passed.
- Real-game startup with `d487b46` was extremely slow, so it was rejected for release;
  `0.2.0-preview` retains the tested PR #251 runtime.

The build adds upstream shared-texture initialization commit `7ef898c2` directly to the
known-working PR #251 head. Unity multithreaded rendering remains enabled.
