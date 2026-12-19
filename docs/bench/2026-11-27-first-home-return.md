# First return to Recent in FrameScrub

Measured on an Apple M4 Max running macOS 27.2.1. The optimized arm64 executable included the debug-only
window lifecycle harness. Each new process opened ten local MP4 fixtures, sent the Close menu item's real
⌘W key equivalent, and measured elapsed time through the next turn and window display. Startup tracing was off.
The run checked the browser's keyboard focus, native toolbar, outer window frame, last playback thumbnail,
folder tab and restored file selection. The two subsequent returns in each process used the same Home view.

| Final interleaved series | First return, median (range), ms | Close handler main-thread CPU, median, ms | Subsequent returns, median, ms | First returns ≤100 ms |
|---|---:|---:|---:|---:|
| HomeScreenKit 0.16.2 and original host, 4 processes | 149.1 (146.5–153.0) | 140.5 | 44.4 | 0/4 |
| Lazy toolbar and browser views plus early host frame restoration, 8 processes | 111.9 (94.9–116.9) | 37.5 | 37.8 | 1/8 |

Deferring the unneeded native toolbar items alone brought the first return to about 120 ms. On Recent the
toolbar omits folder navigation, path, card-style controls, and the house when the host supplies no action.
Navigation installs required items in their usual order and preserves their state and identity. Loading animation
geometry no longer forces a synchronous view layout. The host restores the outer frame after changing
the titlebar style, before the native toolbar takes its measurements.

An earlier eight-process series of the selected implementation measured 88.8–104.3 ms, with five returns
inside 100 ms. The final interleaved comparison above is the acceptance result. At that revision the elapsed-time target remained
open. The native toolbar's first layout and drawing are still on the critical path. A physical Intel Mac
has not been measured for this change.

To repeat, run FrameScrub's optimized executable with its lifecycle harness enabled and startup tracing off:

```sh
FrameScrub --bench-window-lifecycle home "$fresh_state_directory" "$media_directory"/*.mp4
```

Create a fresh state directory for each process. Compare `round=1 visible_ms` separately from later rounds.
`main_cpu_ms` measures the synchronous Close handler. `card_ms` includes asynchronous thumbnail delivery.


## Preparing the first native layout

The host can now prepare a source-bound browser and its active toolbar without navigating to Recent.
The first Home adopts that browser and starts its sidebar request on attachment. The integration test
`preparedToolbarTransfersOnceAndLeavesDataUntilPresentation` checks these lifecycle boundaries.

On the same M4 Max, FrameScrub prepared the split and the first toolbar's controls during file opening.
Attaching the whole toolbar at once produced a 40.4 ms AppKit layout in the unordered window.
Staging individual controls across main-loop turns and finishing a partial row on navigation gave:

| First ⌘W, optimized arm64 | Processes | Median, ms | p95, ms | Maximum, ms | Within 100 ms |
|---|---:|---:|---:|---:|---:|
| Immediately after the first decoded frame | 20 | 86.1 | 92.1 | 92.4 | 20/20 |
| After opening ten files | 20 | 61.3 | 66.3 | 68.3 | 20/20 |

The two scenarios alternated in fresh processes. The elapsed interval includes the real menu action,
a main-loop yield and window display. The host also verified the complete toolbar order, focus,
window frame and folder-tab selection. Set `FRAMESCRUB_BENCH_HOME_LIMIT_MS=100` on the command above
for the per-process assertion and `FRAMESCRUB_BENCH_IMMEDIATE_HOME=1` for the one-file first return.
The host's window-lifecycle bench document contains the CPU, later-return and delayed-write results.
