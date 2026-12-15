import 'package:flutter_test/flutter_test.dart';
import 'package:papyr/core/models/document_kind.dart';
import 'package:papyr/features/tabs/open_tabs.dart';

void main() {
  test('new tabs open next to the one in front; closing picks a neighbour', () {
    final t = OpenTabs()
      ..open('a', DocumentKind.notebook)
      ..open('b', DocumentKind.note)
      ..open('a', DocumentKind.notebook)
      ..open('c', DocumentKind.pdf);
    expect(t.tabs.map((x) => x.id), ['a', 'c', 'b'], reason: 'c opened from a goes right after it');
    expect(t.activeId, 'c');
    expect(t.close('c')?.id, 'b');
    expect(t.activeId, 'b');
    expect(t.close('b')?.id, 'a');
    expect(t.close('a'), isNull);
    expect(t.activeId, isNull);
  });

  test('cycling wraps around; pages are remembered and saved', () {
    final t = OpenTabs()
      ..open('a', DocumentKind.notebook)
      ..open('b', DocumentKind.notebook);
    expect(t.neighbour(1)?.id, 'a');
    expect(t.neighbour(-1)?.id, 'a');
    t.rememberPage('a', 7);
    final restored = OpenTabs()..restore(t.toJson());
    expect(restored.tabs, [
      const DocumentTab('a', DocumentKind.notebook, page: 7),
      const DocumentTab('b', DocumentKind.notebook),
    ]);
    expect(restored.activeId, isNull, reason: 'the app starts in the library');
    expect(restored.tabs.first.route, '/notebook/a');
  });

  test('tabs of deleted documents go; bad saved data is ignored; at most 20', () {
    final t = OpenTabs()
      ..open('a', DocumentKind.notebook)
      ..open('b', DocumentKind.note);
    t.removeMissing({'a'});
    expect(t.tabs.map((x) => x.id), ['a']);
    expect(t.activeId, isNull);
    t.restore({
      'tabs': [
        {'id': 'x', 'kind': 'notebook'},
        {'id': 'x', 'kind': 'notebook'},
        {'kind': 'note'},
        {'id': 'y', 'kind': 'spreadsheet'},
        'junk',
      ],
    });
    expect(t.tabs.map((x) => x.id), ['x']);
    for (var i = 0; i < 25; i++) {
      t.open('d$i', DocumentKind.notebook);
    }
    expect(t.tabs, hasLength(OpenTabs.maxTabs));
    expect(t.tab('d24'), isNotNull);
  });
}
