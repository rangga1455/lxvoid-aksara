import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/changelog.dart';
import 'package:komiflow/core/constants.dart';
import 'package:komiflow/models/app_settings.dart';

void main() {
  test('newest changelog entry matches the app version', () {
    // Fails when the version is bumped without adding release notes.
    expect(kChangelog.first.version, AppConstants.appVersion);
  });

  test('compareVersions handles v prefix, build numbers and lengths', () {
    expect(compareVersions('1.10.0', '1.9.2'), greaterThan(0));
    expect(compareVersions('v1.1.0', '1.1.0+2'), 0);
    expect(compareVersions('1.1', '1.1.0'), 0);
    expect(compareVersions('1.0.0', '1.0.1'), lessThan(0));
  });

  group('changelogSince', () {
    const entries = [
      ChangelogEntry(version: '1.2.0', date: '', sections: {}),
      ChangelogEntry(version: '1.1.0', date: '', sections: {}),
      ChangelogEntry(version: '1.0.0', date: '', sections: {}),
    ];

    test('fresh install shows nothing', () {
      expect(changelogSince('', '1.2.0', entries: entries), isEmpty);
    });

    test('same version shows nothing', () {
      expect(changelogSince('1.2.0', '1.2.0', entries: entries), isEmpty);
    });

    test('skipped versions are all shown, newest first', () {
      final shown = changelogSince('1.0.0', '1.2.0', entries: entries);
      expect(shown.map((e) => e.version), ['1.2.0', '1.1.0']);
    });

    test('entries newer than the installed app are not shown', () {
      final shown = changelogSince('1.0.0', '1.1.0', entries: entries);
      expect(shown.map((e) => e.version), ['1.1.0']);
    });
  });

  test('lastSeenAppVersion survives a save/load round trip', () {
    const s = AppSettings(lastSeenAppVersion: '1.1.0');
    final restored = AppSettings.fromKeyValues(
      s.toKeyValues().map((k, v) => MapEntry(k, v.toString())),
    );
    expect(restored.lastSeenAppVersion, '1.1.0');
    expect(const AppSettings().lastSeenAppVersion, isEmpty);
  });
}
