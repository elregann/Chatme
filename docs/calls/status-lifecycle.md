# Call status lifecycle

This document describes how Chatme maps the internal `CallState` to the three
surfaces that show a call, and why a transport hiccup is not immediately shown
as "Reconnecting".

## One source of truth

`lib/core/utils/call_status_text.dart` owns every visible status label:

```dart
String? callStatusText({
  required CallState state,
  required CallType direction,
});
```

The call screen, the floating call bar and the ongoing-call notification all
render this function. Returning `null` means the surface renders something
else:

- `active` — the screen and the bar show the duration; the notification uses
  Android's own chronometer.
- `error` — the call screen has its own error UI, and the ongoing notification
  is already stopped.

| State | Direction | Call screen | Floating bar | Ongoing notification |
| --- | --- | --- | --- | --- |
| `idle` | incoming | Incoming Call | hidden | incoming-call notification (Answer / Decline) |
| `idle` | outgoing | Calling | hidden | hidden |
| `initializing` | outgoing | Calling | Calling | Calling |
| `initializing` | incoming | Incoming Call | Incoming Call | Incoming Call |
| `connecting` | either | Connecting | Connecting | Connecting |
| `active` | either | duration | duration | system chronometer |
| `reconnecting` | either | Reconnecting | Reconnecting | Reconnecting |
| `ending` | either | Call ended | hidden | removed |
| `idle` after teardown | either | screen closes | hidden | removed |

There is no ringing state. The caller sees Calling until the other side answers, because an acknowledgement only proves that the offer arrived, not that a device is ringing.

The terminal label is `Call ended`. Android has no terminal `CallStyle` state,
so the ongoing notification is removed when the call ends instead of being
turned into a stale "Call ended" notification.

The call screen latches the terminal state via `trackCallEnded`. When
`ending` becomes `idle` during the exit animation, the label stays
"Call ended" instead of falling back to "Calling" for a frame. Any live state
clears the latch, so a reused screen cannot inherit it.

## Reconnect grace

ICE `disconnected` is explicitly transient: it can appear for a few seconds and
resolve on its own. A remote hangup also reaches Chatme through NIP-17 relays
slightly after the media path closes, because the signal has to be gift-wrapped,
published, unwrapped and drained in a batch.

Reacting to the first ICE event therefore makes a normal hangup look like a
network failure. `lib/core/utils/reconnect_grace.dart` holds the visible
"Reconnecting" transition back for `CallConstants.reconnectionGraceMs`
(4 seconds):

1. A call that has never connected ignores `disconnected`. Its 30-second
   connection timeout owns that phase.
2. After the call has connected, `disconnected` or `failed` starts the grace
   window. The state stays `active`, the duration timer keeps running and the
   notification stays quiet.
3. ICE recovering cancels the window. Nothing is shown.
4. A `hangup` cancels the window through `stopCall()`. The call goes straight
   to `ending`.
5. Only when the window elapses without recovery or hangup does the state move
   to `reconnecting` and start the existing deadline/restart machinery.

The window is intentionally longer than the 2–3 seconds usually suggested for
ICE alone. Chatme's hangup path includes NIP-17 relay latency, so the extra
margin prevents the banner from flashing during a normal remote hangup. Genuine
network losses still surface after the window, and the duration timer keeps
running so the screen never looks frozen.

`stopCall()` cancels the window in `_cancelAllTimers()`, and a late `connected`
event is ignored while the call is disposing, `ending` or `idle`. This keeps a
teardown from reviving the `active` state and its notification.

## References

- MDN, [`RTCPeerConnection.iceConnectionState`](https://developer.mozilla.org/en-US/docs/Web/API/RTCPeerConnection/iceConnectionState):
  `disconnected` is a softer check than `failed` and can resolve on its own.
- [RFC 7675](https://datatracker.ietf.org/doc/html/rfc7675), ICE consent
  freshness: consent is checked periodically and expires after 30 seconds.
- Mozilla, [What is ICE?](https://blog.mozilla.org/webrtc/what-is-ice/):
  wait for recovery before restarting ICE.
- Android developers, [Create a call notification](https://developer.android.com/develop/ui/views/notifications/call-style):
  `CallStyle` covers incoming and ongoing calls; a finished call's notification
  is removed.

## Video calls

A video call uses the same states and the same labels. The only difference is the pre answer label of an incoming call: `idle` and `initializing` show Incoming Video Call on the call screen instead of Incoming Call. `incomingCallLabel` and the `mediaType` argument of `callStatusText` decide it. The incoming call notification text is separate and reads Incoming video call.
