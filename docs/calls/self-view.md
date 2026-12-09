# Video call self view

The small tile that shows your own camera during a video call can be dragged anywhere and settles in one of the four screen corners when released.

## Behavior

- The tile starts in the top right corner.
- While it is dragged it follows the finger and is kept inside the movable area. The area stays clear of the call header at the top and the control bar at the bottom, with a 12 pixel margin on the left and right.
- On release the side is decided by where the tile's centre is: the left half of the screen goes left, otherwise right. The vertical corner is decided by where its top edge is in the movable height: the upper half goes up, otherwise down.
- Fling speed and drag distance are not used. A short drag that stays on the same side and in the same half returns to the same corner.
- The tile glides to the corner in 220 ms. A tap still swaps the small and the big picture.

## Reference

The rule is the same as in the open source [Element iOS `PiPView.swift`](https://git.sudo.is/matrix/element-ios/src/branch/develop/Riot/Managers/Call/PiPView.swift): the drop position decides the corner, with no velocity and no distance threshold. [Signal Desktop `CallingPip.tsx`](https://ayakael.net/mirrors/signal-desktop/raw/commit/00efbb321bc82f7776bb63a93e3d1c70e514a066/ts/components/CallingPip.tsx) snaps to the nearest edge instead and was not followed. Telegram and WhatsApp behave similarly in use, but their code could not be read, so they are not used as a source.

## Code map

| File | Symbols |
| --- | --- |
| `lib/calls/pip_corner.dart` | `PipCorner`, `PipBounds`, `pipCornerOrigin`, `clampPipOrigin`, `nearestPipCorner` |
| `lib/calls/video_call_view.dart` | `_pipDragStart`, `_pipDragUpdate`, `_pipDragEnd`, the `AnimatedPositioned` around the tile |
| `test/pip_corner_test.dart` | Rules for corners, clamping and settling |
| `test/video_call_view_test.dart` | Widget tests of the drag behavior |
