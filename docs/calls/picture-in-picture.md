# Video call picture-in-picture

Chatme shows a video call outside the app through Android's system
picture-in-picture window. There is no floating video inside the app itself.

## Inside the app

Back and the down-chevron pop the call screen like a voice call. The page the
user came from is shown again and the call keeps running in the ongoing
notification (`888889`). Tap that notification to return to the call screen.

## Outside the app

When the user leaves Chatme during a live video call, Android shrinks the
activity into its system PiP window. The window stays portrait 9:16, the old
`192x108` landscape footprint rotated to `108x192dp`.

- If the call screen is open, it renders a compact video-only layout.
- If the call screen was popped earlier, `CallPipHost` draws the remote video
  (or the peer avatar while the camera is off) over the activity content.

Tapping the PiP window to expand it brings Chatme back. If the call is still
live and no call screen is open, `CallPipHost` reopens the call screen
automatically, so the user lands back on the video call instead of the page
that happened to be underneath.

Automatic entry is enabled only while the call is live. When the call stops
being live, automatic entry is disabled and an active PiP window is sent back
to the task list with `moveTaskToBack(true)`.

## Pieces

| File | Responsibility |
| --- | --- |
| `lib/calls/call_pip.dart` | Pure show/compact decisions and `CallPipBridge` method channel |
| `lib/calls/call_pip_host.dart` | System PiP video overlay and reopening the call screen |
| `lib/call.dart` | Pops the call screen on Back, reports open screens, compact layout |
| `lib/calls/video_call_view.dart` | `compact` layout with only the remote video |
| `lib/main.dart` | Mounts the host in `MaterialApp.builder`, handles `pipModeChanged` |
| `MainActivity.kt` | `setPipEnabled`, `exitPip`, `onUserLeaveHint`, PiP mode callback |
| `AndroidManifest.xml` | `supportsPictureInPicture` and the 108x192dp window layout |

The host does not inspect the top route. `CallScreenNavigator.openScreensNotifier`
counts open call screens, which works even when the host is above the Navigator
and cannot see routes.
