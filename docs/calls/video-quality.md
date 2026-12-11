# Video call quality

Me, Calls, Video quality lets the user choose how large the video they send is.
The choice applies from the next video call and never touches voice calls.

| Option | Size | Frame rate |
| --- | --- | --- |
| Auto (default) | 960x540 | 24 |
| 360p | 640x360 | 24 |
| 480p | 854x480 | 24 |
| 720p | 1280x720 | 30 |
| 1080p | 1920x1080 | 30 |

## Pieces

| File | Role |
| --- | --- |
| `lib/calls/call_video_quality.dart` | The options, their sizes, and `fromId` for stored values |
| `lib/calls/call_media_constraints.dart` | Builds the `getUserMedia` constraints from the chosen quality |
| `lib/services/app_settings.dart` | Keeps `videoCallQuality` and stores its id under `call_video_quality` |
| `lib/ui/profile/video_call_quality_page.dart` | The picker page |
| `lib/call_manager.dart` | Passes the saved quality when the camera is opened |

## Why plain numbers on Android

The `flutter_webrtc` Android plugin reads `width`, `height` and `frameRate` with
`getConstrainInt`. For a nested value such as `{'ideal': 1280}` it checks the
`ideal` key on the outer map instead of the inner one, so the value is ignored
and the plugin falls back to its own default of 1280x720 at 30 frames per
second. Passing plain numbers makes the chosen size count. Browsers get the
`ideal` form, which is what they expect.

The camera still picks the closest size and frame rate it supports, so a phone
whose front camera cannot do exactly 24 frames per second uses the nearest
range.

## Storage

The stored value is the option `id` (`auto`, `360p`, `480p`, `720p`, `1080p`),
never its label. A missing or unknown value falls back to Auto.
