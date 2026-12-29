from __future__ import annotations

from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
RELEASE_DATA_WF = ROOT / ".github" / "workflows" / "release-data.yml"
BUILD_APK_WF = ROOT / ".github" / "workflows" / "build-apk.yml"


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

    def test_build_apk_watches_plugins_and_offline_fonts(self) -> None:
        text = BUILD_APK_WF.read_text(encoding="utf-8")
        self.assertIn("'plugins/**'", text)
        self.assertIn("'assets/fonts/**'", text)

    def test_build_apk_uses_modern_actions_and_runner_android_sdk(self) -> None:
        text = BUILD_APK_WF.read_text(encoding="utf-8")
        for legacy in (
            "android-actions/setup-android@v3",
            "actions/setup-node@v4",
            "actions/setup-java@v4",
            "gradle/actions/setup-gradle@v4",
            "actions/upload-artifact@v4",
        ):
            self.assertNotIn(legacy, text)
        for current in (
            "actions/setup-node@v7",
            "actions/setup-java@v6",
            "gradle/actions/setup-gradle@v6",
            "actions/upload-artifact@v7",
            "ANDROID_HOME",
            "sdkmanager",
        ):
            self.assertIn(current, text)


if __name__ == "__main__":
    unittest.main()
