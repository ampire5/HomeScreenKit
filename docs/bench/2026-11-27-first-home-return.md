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
inside 100 ms. The final interleaved comparison above is the acceptance result. The elapsed-time target remains
open. The native toolbar's first layout and drawing are still on the critical path. A physical Intel Mac
has not been measured for this change.

To repeat, run FrameScrub's optimized executable with its lifecycle harness enabled and startup tracing off:

```sh
FrameScrub --bench-window-lifecycle home "$fresh_state_directory" "$media_directory"/*.mp4
```

Create a fresh state directory for each process. Compare `round=1 visible_ms` separately from later rounds.
`main_cpu_ms` measures the synchronous Close handler. `card_ms` includes asynchronous thumbnail delivery.
