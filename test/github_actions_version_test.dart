import 'package:android_package_manager/android_package_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/app_sources/github.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/models/version_plan.dart';
import 'package:obtainium/providers/app_json_migration.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';

class _InstalledPackage extends PackageInfo {
    const _InstalledPackage()
        : super(installLocation: AndroidInstallLocation.auto, versionName: '142.2');
}

class _Apps extends Fake implements AppsProvider {
    @override
    bool get isBg => false;

    @override
    Map<String, AppInMemory> apps = {};

    @override
    final SettingsProvider settingsProvider = SettingsProvider();
}

App _app(Map<String, dynamic> settings) => App(
    id: 'com.example.app',
    url: 'https://github.com/example/app',
    author: 'example',
    name: 'App',
    installedVersion: '142.1',
    latestVersion: '142.2',
    preferredApkIndex: 0,
    additionalSettings: settings,
);

void main() {
    TestWidgetsFlutterBinding.ensureInitialized();
    final github = GitHub();
    final capabilities = github.versionCapabilities;
    const enable = {'githubActionsEnabled': true};
    const disable = {'githubActionsEnabled': false};

    test('switching modes preserves unsaved release choices across a reload', () {
        final actions = GitHub.mergeActionsFormValues(github, {
            versionSourceSetting: 'releaseTitle',
            compareInstalledVersionSetting: true,
            installedVersionMatchChoiceSetting: 'code',
            'versionExtractionRegEx': r'^\d+',
            'githubActionsArtifactName': 'normal',
        }, enable);
        applyVersionUiValues(actions, capabilities);
        expect(actions[installedVersionMatchSetting], 'off');
        expect(actions[versionSourceSetting], 'source');
        expect(actions['versionExtractionRegEx'], isEmpty);
        expect(actions.keys.where(versionUiOnlySettingKeys.contains), isEmpty);
        final reloaded = appFromStoredJson(_app(actions).toJson());
        final restored = GitHub.mergeActionsFormValues(
            github, reloaded.additionalSettings, disable,
        );
        applyVersionUiValues(restored, capabilities);
        expect(restored[versionSourceSetting], 'releaseTitle');
        expect(restored[installedVersionMatchSetting], 'code');
        expect(restored['versionExtractionRegEx'], r'^\d+');
        expect(restored['githubActionsArtifactName'], 'normal');
    });

    test('V11 release date and matching backups survive repeated migration', () {
        final legacy = _app({
            ...enable,
            'versionDetection': false,
            'githubActionsRelease_versionDetection': true,
            'githubActionsRelease_useVersionCodeAsOSVersion': false,
            'githubActionsRelease_releaseDateAsVersion': true,
            'versionExtractionRegEx': r'^\d+',
        });
        final first = appFromStoredJson(legacy.toJson());
        final second = appFromStoredJson(first.toJson());
        expect(second.additionalSettings, first.additionalSettings);
        expect(second.additionalSettings[installedVersionMatchSetting], 'off');
        expect(second.additionalSettings[versionSourceSetting], 'source');
        final restored = GitHub.mergeActionsFormValues(
            github, second.additionalSettings, disable,
        );
        expect(restored[versionSourceSetting], 'releaseDate');
        expect(restored['releaseDateAsVersion'], isTrue);
        expect(restored[installedVersionMatchSetting], 'name');
        expect(restored['versionExtractionRegEx'], r'^\d+');
    });

    test('a stale add or edit form cannot reactivate release settings', () {
        final values = <String, dynamic>{
            ...enable,
            versionSourceSetting: 'releaseDate',
            compareInstalledVersionSetting: true,
        };
        applyVersionUiValues(values, capabilities);
        GitHub.normalizeActionsVersion(github, values);
        expect(resolveVersionSource(capabilities, values), VersionSource.source);
        expect(resolveVersionPlan(capabilities, values).matchingEnabled, isFalse);
        expect(values['releaseDateAsVersion'], isFalse);
    });

    test('the Actions form hides only release-specific controls', () {
        final rows = github.combinedAppSpecificSettingFormItems;
        final visible = GitHub.visibleActionsFormItems(rows, github, enable);
        final keys = visible.expand((row) => row).map((item) => item.key);
        expect(keys, containsAll(['githubActionsEnabled', 'trackOnly']));
        for (final key in const [
            versionSourceSetting, compareInstalledVersionSetting,
            'includePrereleases', 'apkFilterRegEx',
        ]) {
            expect(keys, isNot(contains(key)));
        }
        expect(GitHub.visibleActionsFormItems(rows, github, disable), same(rows));
    });

    test('a release warning is suspended until Releases is restored', () {
        final release = autoDisableVersionDetection(_app({}));
        final actions = GitHub.mergeActionsFormValues(
            github, release.additionalSettings, enable,
        );
        expect(activeAutoDisabledSettingNotices(_app(actions)), isEmpty);
        final restored = GitHub.mergeActionsFormValues(github, actions, disable);
        expect(activeAutoDisabledSettingNotices(_app(restored)),
            containsPair(versionDetectionSetting, versionFormatMismatchReason));
    });

    test('a matching APK version and a release regex cannot hide a rerun', () {
        final settings = GitHub.mergeActionsFormValues(
            github, {'versionExtractionRegEx': r'^\d+'}, enable,
        );
        final app = _app(settings);
        final provider = _Apps();
        const installed = _InstalledPackage();
        final checked = provider.reconcileInstallStatus(app, installed) ?? app;
        expect(checked.installedVersion, '142.1');
        provider.apps[app.id] = AppInMemory(checked, null, installed, null);
        expect(provider.findAppIdsWithPendingUpdates(installedOnly: true), [app.id]);
        final removed = provider.reconcileInstallStatus(app, null);
        expect(removed, isNotNull);
        expect(removed!.installedVersion, isNull);
    });

    test('ordinary and custom-host GitHub settings stay intact', () {
        final release = <String, dynamic>{
            versionSourceSetting: 'releaseDate',
            installedVersionMatchSetting: 'code',
        };
        final original = Map<String, dynamic>.from(release);
        GitHub.normalizeActionsVersion(github, release);
        expect(release, original);
        final custom = <String, dynamic>{...release, ...enable};
        GitHub.normalizeActionsVersion(GitHub(hostChanged: true), custom);
        expect(custom, {...original, ...enable});
    });
}
