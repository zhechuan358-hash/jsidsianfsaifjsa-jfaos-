#!/usr/bin/env python3
"""Render documentation from reviewed templates and verifiable source facts.

Only Python's standard library is required. Unsupported source expressions fail
before any document is written; they must be reviewed instead of guessed.
"""
import argparse
import hashlib
import re
import sys
from pathlib import Path, PurePosixPath


class DocumentationError(ValueError):
    pass


def capture(pattern, source, label):
    matches = re.findall(pattern, source, re.S)
    if not matches or len(set(matches)) != 1:
        raise DocumentationError("无法唯一读取 {}，请更新解析规则".format(label))
    return matches[0]


def number(pattern, source, label):
    return int(capture(pattern, source, label).replace("_", ""))


def conversion_table(source):
    kinds = capture(r"enum ConversionKind\s*\{\s*case\s+([^\n]+)", source, "转换分类")
    kinds = [kind.strip() for kind in kinds.split(",")]
    declared = capture(r"enum ConversionFormat[^\{]*\{\s*case\s+([^\n]+)", source, "输出枚举")
    declared = set(part.strip() for part in declared.split(","))
    detection = capture(r"static func detect\([^\n]+\{(.*?)\n\s*\}\s*func targets", source, "输入检测")
    branch = r'if\s+(\[[^\]]+\]\.contains\(ext\)|ext\s*==\s*"[a-z0-9]+")\s*\{\s*return\s+\.([a-z]+)\s*\}'
    inputs = {}
    for condition, kind in re.findall(branch, detection):
        if kind in inputs:
            raise DocumentationError("输入分类重复：" + kind)
        inputs[kind] = re.findall(r'"([a-z0-9]+)"', condition)
    remainder = re.sub(branch, "", detection)
    remainder = re.sub(r"let\s+ext\s*=\s*url\.pathExtension\.lowercased\(\)", "", remainder)
    remainder = re.sub(r'throw ConversionFailure\("[^"\n]*"\)', "", remainder)
    if remainder.strip() or set(inputs) != set(kinds):
        raise DocumentationError("输入检测出现新表达式，请先核对转换方向")
    targets = capture(r"func targets\([^\n]+\{\s*switch self\s*\{(.*?)\n\s*\}\s*\}\s*func note", source, "输出选择")
    cases = re.findall(r"case\s+\.([a-z]+)\s*:\s*return\s+(.*?)(?=\s*case\s+\.|\Z)", targets, re.S)
    if len(cases) != len(kinds) or {kind for kind, _ in cases} != set(kinds):
        raise DocumentationError("输出选择出现新分支，请更新解析规则")
    residue = re.sub(r"case\s+\.([a-z]+)\s*:\s*return\s+(.*?)(?=\s*case\s+\.|\Z)", "", targets, flags=re.S)
    if residue.strip():
        raise DocumentationError("输出选择出现未识别内容")

    def formats(expression):
        if not re.fullmatch(r"\[\s*\.[a-z0-9]+(?:\s*,\s*\.[a-z0-9]+)*\s*\]", expression.strip()):
            raise DocumentationError("输出列表出现新表达式：" + expression.strip())
        values = re.findall(r"\.([a-z0-9]+)", expression)
        if not set(values) <= declared:
            raise DocumentationError("输出列表引用了未知格式")
        return "、".join(value.upper() for value in values)

    rows = []
    for kind, expression in cases:
        expression = expression.strip()
        conditional = re.fullmatch(r'url\.pathExtension\.lowercased\(\)\s*==\s*"([a-z0-9]+)"\s*\?\s*(\[[^\]]+\])\s*:\s*(\[[^\]]+\])', expression)
        if conditional:
            extension, yes, no = conditional.groups()
            if extension not in inputs[kind] or len(inputs[kind]) < 2:
                raise DocumentationError("条件格式与输入列表不匹配")
            rows.append((extension.upper(), formats(yes)))
            rows.append(("、".join(ext.upper() for ext in inputs[kind] if ext != extension), formats(no)))
        else:
            rows.append(("、".join(ext.upper() for ext in inputs[kind]), formats(expression)))
    return "\n".join(["| 输入扩展名 | 可选输出 |", "| --- | --- |"] + ["| {} | {} |".format(*row) for row in rows])


def source_values(root):
    consumed = {}

    def read(name):
        path = root / "FlowCloud" / name
        if not path.is_file():
            raise DocumentationError("缺少源码：" + str(path))
        content = path.read_text(encoding="utf-8")
        consumed[name] = content
        return content

    main = read("main.swift")
    engine = read("ConversionEngine.swift")
    conversion = read("Conversion.swift")
    favorites = read("Favorites.swift")
    aesthetics = read("Aesthetics.swift")
    theme = read("PanelTheme.swift")
    hover = read("HoverContext.swift")
    build = read("build.command")
    if "ScreenRecorder.swift" in build:
        read("ScreenRecorder.swift")
    requirements = read("OfficeConversion/requirements.txt")
    preparation = read("OfficeConversion/prepare.command")
    minimum, default = capture(r"return\s+min\(maximumWidth,\s*max\((\d+),\s*preferredWidth\s*\?\?\s*(\d+)\)\)", main, "面板宽度")
    flags = {
        "download_shelf": "DownloadShelf.swift" in build,
        "automatic_tasks": "ClientTasks.swift" in build,
        "compression": "CompressionEngine.swift" in build,
        "image_archive": "enum AestheticArchive" in aesthetics and "chooseExport(all:true)" in aesthetics,
        "groups": "groups.json" in aesthetics and "func createGroup" in aesthetics,
        "modern_panel": "PanelGeometry.outerRadius" in read("LiquidSurface.swift"),
        "queued_notifications": "pendingBanners" in main,
        "notification_history": "notification-history.json" in main,
        "browser_hover": bool(re.search(r"var allowed\s*:\s*Bool\s*\{\s*!overview\s*\}", hover)),
        "app_updates": "AppUpdater.swift" in build,
    }
    if not flags["browser_hover"] and not re.search(r"var allowed\s*:\s*Bool\s*\{\s*!browser\s*&&\s*!overview\s*\}", hover):
        raise DocumentationError("悬停策略出现新表达式，请核对交互说明")
    for flag, name in [("download_shelf", "DownloadShelf.swift"), ("automatic_tasks", "ClientTasks.swift"), ("compression", "CompressionEngine.swift")]:
        if flags[flag]:
            read(name)
    dependencies = []
    for line in requirements.splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            if not re.fullmatch(r"[A-Za-z0-9_.-]+==[A-Za-z0-9_.+-]+", line):
                raise DocumentationError("依赖不是固定版本，请核对：" + line)
            dependencies.append(line)
    if not dependencies:
        raise DocumentationError("依赖列表为空")
    interpreter = capture(r"(/[^\s]+/python3)\s+-m\s+pip\s+install", preparation, "依赖解释器")
    values = {
        "min_macos": capture(r"<key>LSMinimumSystemVersion</key>\s*<string>([^<]+)</string>", build, "最低系统"),
        "python_path": interpreter,
        "dependencies": "\n".join(dependencies),
        "default_width": default,
        "min_width": minimum,
        "max_width": str(number(r"maximumWidth\s*:\s*CGFloat\s*=\s*(\d+)", main, "最大宽度")),
        "hover_show_ms": str(round(float(capture(r"now-\(entered\s*\?\?\s*now\)\s*>=\s*([0-9.]+)", main, "悬停展开")) * 1000)),
        "hover_hide_ms": str(round(float(capture(r"now-\(left\s*\?\?\s*now\)\s*>=\s*([0-9.]+)", main, "移出收起")) * 1000)),
        "shelf_limit": str(number(r"guard\s+files\.count\s*<\s*(\d+)", main, "暂存上限")),
        "favorites_limit": str(number(r"guard\s+items\.count\s*<\s*(\d+)", favorites, "收藏上限")),
        "images_limit": str(number(r"guard\s+items\.count\s*<\s*(\d+)", aesthetics, "审美上限")),
        "image_mib": "{:g}".format(number(r"guard\s+!data\.isEmpty,data\.count\s*<=\s*([\d_]+)", aesthetics, "图片上限") / (1024 * 1024)),
        "jobs_limit": str(number(r"guard\s+jobs\.count\s*<\s*(\d+)", conversion, "转换任务上限")),
        "file_bytes": "{:,}".format(number(r"guard\s+size\s*<=\s*([\d_]+)", engine, "转换大小上限")),
        "pdf_pages": str(number(r"doc\.pageCount\s*<=\s*(\d+)", engine, "PDF 页数")),
        "conversion_table": conversion_table(engine),
    }
    if flags["modern_panel"]:
        values["outer_radius"] = str(number(r"outerRadius\s*:\s*CGFloat\s*=\s*(\d+)", theme, "主面板圆角"))
    if flags["groups"]:
        values["groups_limit"] = str(number(r"grouping\.groups\.count\s*<\s*(\d+)", aesthetics, "分组上限"))
        values["group_name_limit"] = str(number(r"name\.count\s*<=\s*(\d+)", aesthetics, "分组名称"))
    if flags["app_updates"]:
        read("AppUpdater.swift")
        preparation = read("Sparkle/prepare.command")
        version = read("version.env")
        values["sparkle_version"] = capture(r"(?m)^version=([0-9.]+)$", preparation, "Sparkle 版本")
        values["app_version"] = capture(r"(?m)^APP_VERSION=([0-9.]+)$", version, "应用版本")
        values["update_feed_url"] = capture(r"<key>SUFeedURL</key>\s*<string>([^<]+)</string>", build, "更新订阅地址")
        values["update_interval_hours"] = "{:g}".format(number(r"<key>SUScheduledCheckInterval</key>\s*<integer>(\d+)</integer>", build, "更新检查间隔") / 3600)
    source_data = "\n".join(name + "\n" + consumed[name] for name in sorted(consumed))
    values["source_digest"] = hashlib.sha256(source_data.encode("utf-8")).hexdigest()[:12]
    modules = [("自动下载暂存", "download_shelf"), ("结构化自动任务读取", "automatic_tasks"), ("图片 / 文件压缩", "compression"), ("审美图片分组", "groups"), ("应用自动更新（Sparkle）", "app_updates")]
    values["module_table"] = "\n".join(["| 可选能力 | 当前源码 |", "| --- | --- |"] + ["| {} | {} |".format(label, "已接入" if flags[flag] else "未接入") for label, flag in modules])
    available_tests = ["check-conversion.command", "check-compression.command", "check-office-engine.command", "check-download-shelf.command", "check-automatic-tasks.command", "check-notifications.command", "check-favorites.command", "check-updates.command"]
    values["developer_checks"] = "\n".join("bash Tests/" + name for name in available_tests if (root / "FlowCloud/Tests" / name).is_file())
    values["browser_checks"] = "\n".join("node Tests/" + name for name in ["check-browser-extension.js", "check-image-site.js"] if (root / "FlowCloud/Tests" / name).is_file())
    return values, flags


def render(template, values, flags):
    # A small, explicit template language; no eval or arbitrary code execution.
    # Standalone directives do not add blank lines to lists or Markdown tables.
    template = re.sub(r"(\{%\s*(?:if\s+[a-z_]+|else)\s*%\})\s+(?=\{%\s*(?:else|endif)\s*%\})", r"\1", template)
    template = re.sub(r"(?m)^[ \t]*(\{%[^\n]+%\})[ \t]*\n", r"\1", template)
    stack = []
    output = []
    token = r"(\{%\s*(?:if\s+[a-z_]+|else|endif)\s*%\}|\{\{\s*[a-z_]+\s*\}\})"
    for part in re.split(token, template):
        active = all(frame[1] for frame in stack)
        if part.startswith("{%"):
            directive = part[2:-2].strip()
            if directive.startswith("if "):
                flag = directive[3:]
                if flag not in flags:
                    raise DocumentationError("未知功能条件：" + flag)
                stack.append([flags[flag], flags[flag], False])
            elif directive == "else":
                if not stack or stack[-1][2]:
                    raise DocumentationError("模板 else 不匹配")
                stack[-1][1] = not stack[-1][0]
                stack[-1][2] = True
            elif directive == "endif":
                if not stack:
                    raise DocumentationError("模板 endif 不匹配")
                stack.pop()
        elif active:
            if part.startswith("{{"):
                key = part[2:-2].strip()
                if key not in values:
                    raise DocumentationError("未知文档字段：" + key)
                output.append(values[key])
            else:
                output.append(part)
    if stack:
        raise DocumentationError("模板功能条件未闭合")
    result = "".join(output)
    if "{{" in result or "{%" in result:
        raise DocumentationError("模板存在未识别标记")
    return re.sub(r"\n{3,}", "\n\n", result).rstrip() + "\n"


def homepage_section(document):
    lines = document.splitlines()[2:]
    output = []
    fence = None
    for line in lines:
        match = re.match(r"^\s*(`{3,}|~{3,})", line)
        if match:
            mark = match[1][0]
            fence = None if fence == mark else mark
        elif fence is None:
            line = re.sub(r"^(#{1,5}) ", r"\1# ", line)
            def link(match):
                target = match[1]
                if re.match(r"[a-zA-Z][a-zA-Z0-9+.-]*:", target) or target.startswith(("#", "/")):
                    return match[0]
                path = str(PurePosixPath("docs") / target)
                parts = []
                for part in path.split("/"):
                    if part == "..":
                        if parts:
                            parts.pop()
                    elif part != ".":
                        parts.append(part)
                return "](" + "/".join(parts) + ")"
            line = re.sub(r"\]\(([^)]+)\)", link, line)
        output.append(line)
    return "\n".join(output).strip()


def generate(root):
    values, flags = source_values(root)
    templates = root / "docs/templates"
    outputs = {}
    for name in ["功能说明", "安装指南"]:
        outputs["docs/" + name + ".md"] = render((templates / (name + ".md.in")).read_text(encoding="utf-8"), values, flags)
    values["full_features"] = homepage_section(outputs["docs/功能说明.md"])
    values["full_installation"] = homepage_section(outputs["docs/安装指南.md"])
    outputs["README.md"] = render((templates / "README.md.in").read_text(encoding="utf-8"), values, flags)
    return outputs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--check", action="store_true", help="只检查文档是否已同步")
    args = parser.parse_args()
    root = args.root.resolve()
    try:
        outputs = generate(root)
        changed = [name for name, content in outputs.items() if not (root / name).is_file() or (root / name).read_text(encoding="utf-8") != content]
        if args.check:
            if changed:
                print("文档待同步：" + "、".join(changed), file=sys.stderr)
                return 1
        else:
            for name in changed:
                (root / name).write_text(outputs[name], encoding="utf-8")
        print("文档已同步" if not changed else "已更新：" + "、".join(changed))
        return 0
    except (DocumentationError, OSError) as error:
        print("文档同步失败：" + str(error), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
