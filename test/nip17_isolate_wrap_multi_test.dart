// nip17_isolate_wrap_multi_test.dart

import 'package:bip340/bip340.dart' as bip340;
import 'package:chatme/core/crypto/nip17.dart';
import 'package:chatme/core/crypto/nip17_isolate.dart';
import 'package:flutter_test/flutter_test.dart';

String _key(int n) => n.toRadixString(16).padLeft(64, '0');

void main() {
  final alicePriv = _key(1);
  final bobPriv = _key(2);
  final alicePub = bip340.getPublicKey(alicePriv);
  final bobPub = bip340.getPublicKey(bobPriv);

  test('isolate wrapMulti shares one rumor and both sides can unwrap it',
      () async {
    final wrapped = await Nip17Isolate.wrapMulti(
      plaintext: 'off the ui thread',
      senderPrivkey: alicePriv,
      senderPubkey: alicePub,
      receiverPubkeys: [bobPub, alicePub],
      rumorReceiverPubkey: bobPub,
      replyToId: 'a' * 64,
    );

    expect(wrapped, hasLength(2));
    expect(wrapped[0].rumorId, wrapped[1].rumorId);
    expect(wrapped[0].giftWrapId, isNot(wrapped[1].giftWrapId));

    final forBob = await Nip17.unwrap(
      giftWrapEvent: wrapped[0].giftWrap,
      receiverPrivkey: bobPriv,
      receiverPubkey: bobPub,
    );
    final forSelf = await Nip17.unwrap(
      giftWrapEvent: wrapped[1].giftWrap,
      receiverPrivkey: alicePriv,
      receiverPubkey: alicePub,
    );

    expect(forBob.plaintext, 'off the ui thread');
    expect(forSelf.plaintext, 'off the ui thread');
    expect(forBob.senderPubkey, alicePub);
    expect(forBob.replyToId, 'a' * 64);
    expect(forBob.rumorId, wrapped[0].rumorId);
  });

  test('isolate wrapMulti keeps the pinned timestamp and the file kind', () async {
    const pinnedTs = 1700000000;

    final wrapped = await Nip17Isolate.wrapMulti(
      plaintext: 'https://example.test/file',
      senderPrivkey: alicePriv,
      senderPubkey: alicePub,
      receiverPubkeys: [bobPub, alicePub],
      rumorReceiverPubkey: bobPub,
      forcedTimestampSec: pinnedTs,
      kind: Nip17.kindFile,
      customTags: [
        ['p', bobPub],
        ['file-type', 'image/jpeg'],
      ],
    );

    expect(wrapped[0].rumorTimestamp, pinnedTs);

    final result = await Nip17.unwrap(
      giftWrapEvent: wrapped[0].giftWrap,
      receiverPrivkey: bobPriv,
      receiverPubkey: bobPub,
    );

    expect(result.rumorKind, Nip17.kindFile);
    expect(
      result.rumorTags.any((t) => t.first == 'file-type' && t[1] == 'image/jpeg'),
      isTrue,
    );
  });
}
