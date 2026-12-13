# Video call picture-in-picture

Chatme shows a video call outside the app through Android's system
picture-in-picture window. There is no floating video inside the app itself.

Android shrinks a whole activity into the PiP window, so one activity cannot
show both a full page and a PiP window. Chatme therefore uses two ways:

1. Back from the call screen, or Back on the main page, opens a second native
   activity (`PipVideoActivity`) in its own task. It draws only the remote
   video and enters PiP, while the page the user came from stays full screen.
   Signal Android uses the same layout: its call activity declares
   `taskAffinity=".calling"` and `launchMode="singleTask"` and is launched with
   `FLAG_ACTIVITY_NEW_TASK`.
2. Home, or the Home gesture, shrinks the main activity itself.

## Inside the app

Back and the down-chevron pop the call screen like a voice call. The page the
user came from is shown again and the call keeps running in the ongoing
notification (`888889`). For a live video call the screen also asks native code
for the PiP window (`CallPipWindow.openIfLive`), so the previous page and the
PiP window are visible together. Back on the main page does the same and then
moves the app to the back.

`PipVideoActivity` looks up the remote `VideoTrack` through
`getRemoteTrack(trackId)` on the `FlutterWebRTCPlugin` of the engine that runs
the call, taken from `flutterEngine.plugins` in `MainActivity`. It does not use
`FlutterWebRTCPlugin.sharedSingleton`, because a background engine can replace
that instance with one that knows no peer connection. The track is rendered in
a `SurfaceViewRenderer` that shares the plugin's EGL context. When the remote
camera is off it shows the peer name on black. While a video is shown the window
is translucent with a transparent background and opens without an activity
animation, so there is no dark screen between the call screen and the PiP
window. `CallPipHost` calls
`CallPipWindow.sync` when the remote video changes.

Tapping the PiP window starts `MainActivity` with `openCall`, which makes Dart
open the call screen. The PiP window is closed when the call stops being live,
when a call screen opens, and when the user dismisses it. While the window
exists, `MainActivity` does not enter PiP by itself.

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

When the native PiP window is expanded, it turns dark at once so the system
expand animation, which differs per device, never shows half finished. After
50 ms the call screen opens without a route animation and its controls fade in
over 450 ms.

Automatic entry is enabled only while the call is live. When the call stops
being live, automatic entry is disabled and an active PiP window is sent back
to the task list with `moveTaskToBack(true)`.

## Pieces

| File | Responsibility |
| --- | --- |
| `lib/calls/call_pip.dart` | Pure show/compact/open decisions, `CallPipBridge` and `CallPipWindow` method channels |
| `lib/calls/call_pip_host.dart` | System PiP video overlay and reopening the call screen |
| `lib/call.dart` | Pops the call screen on Back, opens the PiP window, reports open screens, compact layout |
| `lib/calls/video_call_view.dart` | `compact` layout with only the remote video |
| `lib/main.dart` | Mounts the host in `MaterialApp.builder`, handles `pipModeChanged` |
| `MainActivity.kt` | `showPipWindow`, `updatePipWindow`, `closePipWindow`, `setPipEnabled`, `exitPip`, `onUserLeaveHint`, PiP mode callback |
| `PipVideoActivity.kt` | Native PiP window in its own task that renders the remote video |
| `AndroidManifest.xml` | `supportsPictureInPicture` and the 108x192dp window layout |

The host does not inspect the top route. `CallScreenNavigator.openScreensNotifier`
counts open call screens, which works even when the host is above the Navigator
and cannot see routes.
