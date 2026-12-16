import importlib.util
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


REPOSITORY = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("sync_docs", REPOSITORY / "scripts/sync_docs.py")
SYNC = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(SYNC)


class DocumentationIntegrationTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        shutil.copytree(REPOSITORY / "docs/templates", self.root / "docs/templates")
        sources = ["main.swift", "ScreenRecorder.swift", "ConversionEngine.swift", "Conversion.swift", "Favorites.swift", "Aesthetics.swift", "PanelTheme.swift", "HoverContext.swift", "LiquidSurface.swift", "build.command", "OfficeConversion/requirements.txt", "OfficeConversion/prepare.command", "DownloadShelf.swift", "ClientTasks.swift", "CompressionEngine.swift"]
        sources += [str(path.relative_to(REPOSITORY / "FlowCloud")) for path in (REPOSITORY / "FlowCloud/Tests").glob("check-*") if path.is_file()]
        sources += ["AppUpdater.swift", "Sparkle/prepare.command", "version.env"]
        for name in sources:
            path = REPOSITORY / "FlowCloud" / name
            if path.is_file():
                target = self.root / "FlowCloud" / name
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(path, target)

    def run_sync(self, *args):
        return subprocess.run([sys.executable, str(REPOSITORY / "scripts/sync_docs.py"), "--root", str(self.root), *args], capture_output=True, text=True)

    def test_source_changes_reach_both_documents_and_homepage(self):
        before = SYNC.generate(self.root)
        source = self.root / "FlowCloud/main.swift"
        source.write_text(re.sub(r"preferredWidth\s*\?\?\s*\d+", "preferredWidth ?? 584", source.read_text()), encoding="utf-8")
        engine = self.root / "FlowCloud/ConversionEngine.swift"
        engine.write_text(engine.read_text().replace("case .image: return [.png,.jpg,.tiff,.bmp,.pdf]", "case .image: return [.png,.jpg,.pdf]"), encoding="utf-8")
        requirements = self.root / "FlowCloud/OfficeConversion/requirements.txt"
        requirements.write_text(requirements.read_text().replace("openpyxl==3.1.5", "openpyxl==3.1.6"), encoding="utf-8")
        after = SYNC.generate(self.root)
        for name in ["docs/功能说明.md", "README.md"]:
            self.assertNotEqual(before[name], after[name])
            self.assertIn("**584 pt**", after[name])
            self.assertIn("| PNG、JPG、JPEG、TIF、TIFF、BMP、GIF、HEIC、HEIF、WEBP | PNG、JPG、PDF |", after[name])
        for name in ["docs/安装指南.md", "README.md"]:
            self.assertIn("openpyxl==3.1.6", after[name])
            self.assertNotIn("openpyxl==3.1.5", after[name])

    def test_unbuilt_optional_modules_are_not_advertised(self):
        path = self.root / "FlowCloud/build.command"
        text = path.read_text()
        for name in ["DownloadShelf.swift", "CompressionEngine.swift", "ClientTasks.swift"]:
            text = text.replace(name, "")
        path.write_text(text, encoding="utf-8")
        outputs = SYNC.generate(self.root)
        for name in ["docs/功能说明.md", "README.md"]:
            self.assertIn("| 自动下载暂存 | 未接入 |", outputs[name])
            self.assertIn("| 结构化自动任务读取 | 未接入 |", outputs[name])
            self.assertIn("| 图片 / 文件压缩 | 未接入 |", outputs[name])
            self.assertNotIn("JPEG 图片压缩", outputs[name])
            self.assertNotIn("### 5.2 自动下载暂存\n\n- 首次启动", outputs[name])

    def test_image_limit_ignores_drop_payload_size(self):
        path = self.root / "FlowCloud/Aesthetics.swift"
        path.write_text("// data.count<=4096 is a drag payload limit\n" + path.read_text(), encoding="utf-8")
        outputs = SYNC.generate(self.root)
        self.assertIn("单张原文件不超过 **16 MiB**", outputs["docs/功能说明.md"])

    def test_updater_config_reaches_generated_documents(self):
        source = self.root / "FlowCloud/build.command"
        source.write_text(source.read_text().replace("<integer>3600</integer>", "<integer>7200</integer>"), encoding="utf-8")
        outputs = SYNC.generate(self.root)
        for name in ["README.md", "docs/功能说明.md", "docs/安装指南.md"]:
            self.assertIn("每 2 小时", outputs[name])
        source.write_text(source.read_text().replace("AppUpdater.swift", ""), encoding="utf-8")
        self.assertIn("| 应用自动更新（Sparkle） | 未接入 |", SYNC.generate(self.root)["docs/功能说明.md"])

    def test_check_and_repeated_generation_are_idempotent(self):
        self.assertNotEqual(self.run_sync("--check").returncode, 0)
        self.assertEqual(self.run_sync().returncode, 0)
        snapshots = {name: (self.root / name).stat().st_mtime_ns for name in SYNC.generate(self.root)}
        self.assertEqual(self.run_sync().returncode, 0)
        self.assertEqual(self.run_sync("--check").returncode, 0)
        self.assertEqual(snapshots, {name: (self.root / name).stat().st_mtime_ns for name in snapshots})

    def test_unknown_source_fails_without_changing_any_output(self):
        self.assertEqual(self.run_sync().returncode, 0)
        before = {name: (self.root / name).read_bytes() for name in SYNC.generate(self.root)}
        path = self.root / "FlowCloud/ConversionEngine.swift"
        path.write_text(path.read_text().replace("case .image: return [.png,.jpg,.tiff,.bmp,.pdf]", "case .image: return availableImageTargets(url)"), encoding="utf-8")
        result = self.run_sync()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("文档同步失败", result.stderr)
        self.assertEqual(before, {name: (self.root / name).read_bytes() for name in before})

    def test_invalid_template_fails_before_writing(self):
        self.assertEqual(self.run_sync().returncode, 0)
        before = (self.root / "docs/功能说明.md").read_bytes()
        template = self.root / "docs/templates/README.md.in"
        template.write_text(template.read_text() + "\n{{ unknown_field }}", encoding="utf-8")
        result = self.run_sync()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(before, (self.root / "docs/功能说明.md").read_bytes())

    def test_homepage_links_and_fenced_commands(self):
        outputs = SYNC.generate(self.root)
        homepage = outputs["README.md"]
        self.assertNotIn("](../FlowCloud/", homepage)
        self.assertNotIn("](../AGENTS.md)", homepage)
        self.assertIn("](FlowCloud/通知接入说明.md)", homepage)
        self.assertIn("](docs/自动更新说明.md)", homepage)
        self.assertIn('BUILD_ONLY=1 bash build.command', homepage)
        self.assertNotIn("{{", homepage)
        self.assertNotIn("{%", homepage)
        for name, content in outputs.items():
            self.assertIsNone(re.search(r"(?m)^\|[^\n]+\|\n\n+\|", content), name)


if __name__ == "__main__":
    unittest.main()
