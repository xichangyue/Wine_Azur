# DXMT coherent event candidate — 2026-11-26

## Candidate

- Runtime: runtime/candidates/dxmt-coherent-event-pr251
- Upstream: 3Shain/dxmt pull request 251
- Workflow run: 42577539660
- Head: 8c928226eb7e369db5a590112c45106a395ef1a4
- Relevant commit: cedbd056d2866b6d46f8938ad935f03eed6c1e60
- Configuration: d3d11.coherentEventCompletion = True

The candidate keeps Unity multithreaded rendering enabled. It changes D3D11 event
completion accounting so that a completed event covers earlier queries and avoids
using a separately GPU-signalled event for each D3D11 event query.

## Control result

The current DXMT v0.80 runtime passed the 180-frame D3D11 render and pixel-readback
probe. The event-order probe failed on round 0, index 0: the event query returned
completion while the preceding timestamp query still returned S_FALSE.

Log directory:

- tests/results/current-20261126-160524-1061d360

## Candidate result

Three candidate runs passed:

- 540 rendered and presented frames in total, including pixel readback and resize.
- 7,680 event/timestamp ordering pairs in total.
- Device removed reason remained zero.
- No matching GPU fault, hang, timeout, reset, panic, or non-scrubbed-event report
  appeared in the checked system log interval.

Log directories:

- tests/results/coherent-20261126-160641-3bc9a452
- tests/results/coherent-20261126-161205-d92686de
- tests/results/coherent-20261126-161243-073b6144

The game candidate uses a cloned prefix at
~/Games/Azur Promilia/prefix-dxmt-coherent-pr251. The current prefix remains unchanged.
