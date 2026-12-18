import 'package:chatme/call_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('shouldSendCallCancelSignal', () {
    test('outgoing call before offer dispatch sends nothing', () {
      expect(
        CallManager.shouldSendCallCancelSignal(
          direction: CallType.outgoing,
          wasConnected: false,
          outgoingOfferDispatched: false,
        ),
        isFalse,
      );
    });

    test('outgoing call after offer dispatch sends hangup/cancel', () {
      expect(
        CallManager.shouldSendCallCancelSignal(
          direction: CallType.outgoing,
          wasConnected: false,
          outgoingOfferDispatched: true,
        ),
        isTrue,
      );
    });

    test('connected outgoing call still sends hangup', () {
      expect(
        CallManager.shouldSendCallCancelSignal(
          direction: CallType.outgoing,
          wasConnected: true,
          outgoingOfferDispatched: true,
        ),
        isTrue,
      );
    });

    test('incoming call end still sends hangup', () {
      expect(
        CallManager.shouldSendCallCancelSignal(
          direction: CallType.incoming,
          wasConnected: false,
          outgoingOfferDispatched: false,
        ),
        isTrue,
      );
    });
  });
}
