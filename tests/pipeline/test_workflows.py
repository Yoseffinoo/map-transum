from __future__ import annotations

from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
RELEASE_DATA_WF = ROOT / ".github" / "workflows" / "release-data.yml"
BUILD_APK_WF = ROOT / ".github" / "workflows" / "build-apk.yml"
APP_BUILD_GRADLE = ROOT / "android" / "app" / "build.gradle.kts"
ANDROID_MANIFEST = ROOT / "android" / "app" / "src" / "main" / "AndroidManifest.xml"


class TestWorkflowContracts(unittest.TestCase):
    def test_release_data_uses_checkout_v7_not_v4(self) -> None:
        text = RELEASE_DATA_WF.read_text(encoding="utf-8")
        self.assertNotIn("actions/checkout@v4", text)
        self.assertIn("actions/checkout@v7", text)

    def test_build_apk_uses_checkout_v7_not_v4(self) -> None:
        text = BUILD_APK_WF.read_text(encoding="utf-8")
        self.assertNotIn("actions/checkout@v4", text)
        self.assertIn("actions/checkout@v7", text)

    def test_release_data_sends_user_agent_to_protomaps(self) -> None:
        text = RELEASE_DATA_WF.read_text(encoding="utf-8")
        self.assertIn("build-metadata.protomaps.dev/builds.json", text)
        self.assertIn("User-Agent", text)

    def test_release_data_triggers_on_push_and_checks_skip_pmtiles_explicitly(self) -> None:
        text = RELEASE_DATA_WF.read_text(encoding="utf-8")
        self.assertIn("push:", text)
        self.assertIn("'pipeline/**'", text)
        self.assertIn("'.github/workflows/release-data.yml'", text)
        self.assertIn("inputs.skip_pmtiles != true", text)
        self.assertNotIn("!inputs.skip_pmtiles", text)

    def test_build_apk_watches_flutter_paths_and_offline_fonts(self) -> None:
        text = BUILD_APK_WF.read_text(encoding="utf-8")
        for path_entry in (
            "'lib/**'",
            "'android/**'",
            "'pubspec.yaml'",
            "'pubspec.lock'",
            "'assets/fonts/**'",
            "'scripts/bundle-release-assets.mjs'",
            "'.github/workflows/build-apk.yml'",
            "'test/**'",
        ):
            self.assertIn(path_entry, text)

    def test_build_apk_uses_flutter_java_21_and_modern_actions(self) -> None:
        text = BUILD_APK_WF.read_text(encoding="utf-8")
        for legacy in (
            "android-actions/setup-android@v3",
            "actions/setup-node@v4",
            "actions/setup-java@v4",
            "gradle/actions/setup-gradle@v4",
            "actions/upload-artifact@v4",
            "npx expo prebuild",
        ):
            self.assertNotIn(legacy, text)
        for current in (
            "actions/setup-java@v6",
            "java-version: '21'",
            "distribution: temurin",
            "subosito/flutter-action@v2",
            "channel: stable",
            "node scripts/bundle-release-assets.mjs",
            "--out-dir android/app/src/main/assets",
            "flutter pub get",
            "flutter analyze",
            "flutter test",
            "flutter build apk --release",
            "--target-platform android-arm64",
            "--target-platform android-x64",
            "-PtargetAbis=x86_64",
            "--dart-define=RELEASE_REPO=",
            "--dart-define=RELEASE_TAG=",
            "actions/upload-artifact@v7",
            "transum-map-release-arm64-v8a",
            "transum-map-release-x86_64",
            "build/app/outputs/flutter-apk/app-release.apk",
        ):
            self.assertIn(current, text)

    def test_android_gradle_and_manifest_constraints(self) -> None:
        gradle = APP_BUILD_GRADLE.read_text(encoding="utf-8")
        self.assertIn('namespace = "com.personal.transummap"', gradle)
        self.assertIn('applicationId = "com.personal.transummap"', gradle)
        self.assertIn("minSdk = 29", gradle)
        self.assertIn("targetSdk = 36", gradle)
        self.assertIn("arm64-v8a", gradle)
        self.assertIn('findProperty("targetAbis")', gradle)
        self.assertIn("JavaVersion.VERSION_21", gradle)
        self.assertIn("JvmTarget.JVM_21", gradle)

        manifest = ANDROID_MANIFEST.read_text(encoding="utf-8")
        for perm in (
            "android.permission.INTERNET",
            "android.permission.ACCESS_COARSE_LOCATION",
            "android.permission.ACCESS_FINE_LOCATION",
            "android.permission.VIBRATE",
        ):
            self.assertIn(perm, manifest)
        self.assertNotIn("ACCESS_BACKGROUND_LOCATION", manifest)
        self.assertIn('android:windowSoftInputMode="adjustResize"', manifest)
        self.assertIn('android:enableOnBackInvokedCallback="true"', manifest)


if __name__ == "__main__":
    unittest.main()
