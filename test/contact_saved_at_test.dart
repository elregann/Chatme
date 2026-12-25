import 'package:chatme/models/contact.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('new or unsaved contact gets the current time', () {
    expect(Contact.savedAtOnSave(wasSaved: false, current: 0, nowMs: 500), 500);
  });

  test('unsaved chat partner with an old value is stamped again', () {
    expect(Contact.savedAtOnSave(wasSaved: false, current: 100, nowMs: 500), 500);
  });

  test('already saved contact keeps its time on rename', () {
    expect(Contact.savedAtOnSave(wasSaved: true, current: 100, nowMs: 500), 100);
  });

  test('saved contact from before the field existed gets a time', () {
    expect(Contact.savedAtOnSave(wasSaved: true, current: 0, nowMs: 500), 500);
  });

  test('savedAt defaults to 0 for a plain contact', () {
    expect(Contact(pubkey: 'a', name: 'a').savedAt, 0);
  });
}
