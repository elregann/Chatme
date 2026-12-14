# Proximity screen off

During a voice call held to the ear, the screen turns off so a cheek cannot
press buttons. Android does this itself: the call screen asks the
`proximity_sensor` plugin to hold the system proximity screen off lock, and
Chatme draws nothing of its own.

The lock is held only while it makes sense, decided by
`shouldUseProximityScreenOff` in `lib/calls/call_proximity.dart`:

| Situation | Screen off near the ear |
| --- | --- |
| Voice call, speaker off | Yes |
| Voice call, speaker on | No (the phone is not at the ear, for example while playing a game) |
| Video call | No |
| Web | No |

`CallScreen` re-evaluates this when the speaker is toggled, when the call state
changes, and when a ringing voice call turns out to be a video call. The plugin
takes the lock when its sensor stream is listened to, so turning it off
cancels the stream and turning it on sets the flag first and listens again.
Closing the call screen cancels the stream and releases the lock.
