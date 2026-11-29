#!/usr/bin/env python3
"""Sync TiebaFrosted fork with upstream ashshay/TiebaFrosted.

Merges upstream/main into the current branch while preserving:
- Local vendored plugins (`plugins/prism_ui`, `plugins/dynamic_color`)
- Bundled 127 new-style Tieba yellow-bean emoticons (`assets/emoticons/`)
- Emoticon rendering call sites (`assetPath: TiebaEmoticons.assetPathForId(id)`)
- Fixed Android release signing (`android/app/build.gradle.kts` reading `android/key.properties`)
- Fork in-app updater pointing to `BigSaltyMan/TiebaFrosted` & preferring `arm64` APKs
- Fork repository attribution in `lib/ui/pages/about_page.dart`
- Minimum Android Gradle Plugin version (>= 9.1.1) for Flutter 3.50+
- Fork CI workflows (`.github/workflows/`)
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

UPSTREAM_URL = "https://github.com/ashshay/TiebaFrosted.git"
UPSTREAM_BRANCH = "main"
FORK_OWNER = "BigSaltyMan"
FORK_REPO = "TiebaFrosted"
MIN_AGP_VERSION = (9, 1, 1)


def run(
    cmd: list[str],
    *,
    check: bool = True,
    capture: bool = True,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        check=check,
        text=True,
        encoding="utf-8",
        errors="replace",
        capture_output=capture,
    )


def parse_semver(ver: str) -> tuple[int, ...]:
    nums = [int(x) for x in re.findall(r"\d+", ver)]
    return tuple(nums[:3]) if nums else (0, 0, 0)


def write_github_output(values: dict[str, str]) -> None:
    out_path = os.environ.get("GITHUB_OUTPUT")
    if not out_path:
        for k, v in values.items():
            print(f"[output] {k}={v}")
        return
    with open(out_path, "a", encoding="utf-8") as f:
        for k, v in values.items():
            if "\n" in v:
                f.write(f"{k}<<EOF\n{v}\nEOF\n")
            else:
                f.write(f"{k}={v}\n")


def emit_error(title: str, msg: str) -> None:
    clean = msg.replace("\r", " ").replace("\n", " ").strip()
    print(f"::error title={title}::{clean}", file=sys.stderr)


def patch_pubspec_yaml(text: str) -> str:
    # 1. Rewrite hardcoded author local plugin paths to vendored plugins/
    text = re.sub(
        r"path:\s*[^\r\n]*plugins/prism_ui",
        "path: plugins/prism_ui",
        text,
    )
    text = re.sub(
        r"path:\s*[^\r\n]*plugins/dynamic_color",
        "path: plugins/dynamic_color",
        text,
    )

    # 2. Ensure assets/emoticons/ is registered under flutter: assets:
    if "- assets/emoticons/" not in text:
        if re.search(r"^\s*assets:\s*$", text, flags=re.MULTILINE):
            text = re.sub(
                r"(^\s*assets:\s*(?:\r?\n(?:\s*#[^\r\n]*|\s*-\s*[^\r\n]*))*)",
                r"\1\n    # 新版高清贴吧黄豆与移动端默认表情。\n    - assets/emoticons/",
                text,
                count=1,
                flags=re.MULTILINE,
            )
        else:
            text = text.rstrip() + "\n  assets:\n    - assets/emoticons/\n"
    return text


def patch_pubspec_lock(text: str) -> str:
    text = re.sub(
        r'path:\s*"[^"]*plugins/prism_ui"\r?\n(\s*)relative:\s*false',
        r'path: "plugins/prism_ui"\n\1relative: true',
        text,
    )
    text = re.sub(
        r'path:\s*"[^"]*plugins/dynamic_color"\r?\n(\s*)relative:\s*false',
        r'path: "plugins/dynamic_color"\n\1relative: true',
        text,
    )
    return text


def patch_analysis_options(text: str) -> str:
    if "plugins/**" not in text:
        if re.search(r"^\s*exclude:\s*$", text, flags=re.MULTILINE):
            text = re.sub(
                r"(^\s*exclude:\s*(?:\r?\n\s*-\s*[^\r\n]*)*)",
                r"\1\n    - plugins/**",
                text,
                count=1,
                flags=re.MULTILINE,
            )
    return text


def patch_third_party_notices(text: str) -> str:
    text = text.replace("`FlClash/plugins/prism_ui`", "`plugins/prism_ui`")
    text = text.replace("`FlClash/plugins/dynamic_color`", "`plugins/dynamic_color`")
    if "assets/emoticons/" not in text:
        text = text.rstrip() + "\n- `assets/emoticons/`：贴吧移动端新版高清黄豆及客户端默认表情资源。\n"
    return text


def sync_android_gradle_versions(repo: Path) -> None:
    settings_file = repo / "android/settings.gradle.kts"
    if not settings_file.exists():
        return
    txt = settings_file.read_text(encoding="utf-8")

    agp_match = re.search(
        r'(id\("com\.android\.application"\)\s+version\s+")([^"]+)(")',
        txt,
    )
    agp_ver = "9.1.1"
    if agp_match:
        current = agp_match.group(2)
        if parse_semver(current) < MIN_AGP_VERSION:
            txt = (
                txt[: agp_match.start()]
                + agp_match.group(1)
                + agp_ver
                + agp_match.group(3)
                + txt[agp_match.end() :]
            )
            settings_file.write_text(txt, encoding="utf-8")
        else:
            agp_ver = current

    kotlin_match = re.search(
        r'id\("org\.jetbrains\.kotlin\.android"\)\s+version\s+"([^"]+)"',
        txt,
    )
    kotlin_ver = kotlin_match.group(1) if kotlin_match else "2.4.0"

    dc_gradle = repo / "plugins/dynamic_color/android/build.gradle.kts"
    if dc_gradle.exists():
        dc_txt = dc_gradle.read_text(encoding="utf-8")
        dc_txt = re.sub(
            r'classpath\("com\.android\.tools\.build:gradle:[^"]+"\)',
            f'classpath("com.android.tools.build:gradle:{agp_ver}")',
            dc_txt,
        )
        dc_txt = re.sub(
            r'classpath\("org\.jetbrains\.kotlin:kotlin-gradle-plugin:[^"]+"\)',
            f'classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:{kotlin_ver}")',
            dc_txt,
        )
        dc_gradle.write_text(dc_txt, encoding="utf-8")


def patch_emoticon_callsites(text: str) -> str:
    """Ensure RichEmoticonNode -> TiebaEmoticonImage sites pass assetPath."""
    pattern = re.compile(
        r"(case RichEmoticonNode\(:final id, :final name\):\r?\n"
        r"(\s+))final url = TiebaEmoticons\.urlForId\(id\);\r?\n"
        r"\2if \(url\.isEmpty\) \{\r?\n"
        r"([\s\S]*?)"
        r"(\s+)child: TiebaEmoticonImage\(\r?\n"
        r"(\s+)url: url,",
        flags=re.MULTILINE,
    )

    def repl(m: re.Match[str]) -> str:
        indent = m.group(2)
        middle = m.group(3)
        child_indent = m.group(4)
        arg_indent = m.group(5)
        return (
            f"{m.group(1)}final assetPath = TiebaEmoticons.assetPathForId(id);\n"
            f"{indent}final url = TiebaEmoticons.urlForId(id);\n"
            f"{indent}if (assetPath == null && url.isEmpty) {{\n"
            f"{middle}"
            f"{child_indent}child: TiebaEmoticonImage(\n"
            f"{arg_indent}assetPath: assetPath,\n"
            f"{arg_indent}url: url,"
        )

    return pattern.sub(repl, text)


def patch_app_build_gradle(text: str) -> str:
    """Ensure android/app/build.gradle.kts uses key.properties release signing when present."""
    if "hasReleaseSigning" in text and "key.properties" in text:
        return text

    imports = "import java.io.FileInputStream\nimport java.util.Properties\n\n"
    if "import java.util.Properties" not in text:
        text = imports + text

    props_block = (
        "\nval keystoreProperties = Properties()\n"
        'val keystorePropertiesFile = rootProject.file("key.properties")\n'
        "val hasReleaseSigning = keystorePropertiesFile.exists().also { exists ->\n"
        "    if (exists) {\n"
        "        FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }\n"
        "    }\n"
        "}\n\n"
    )
    if "val hasReleaseSigning" not in text:
        text = re.sub(
            r"(plugins\s*\{[\s\S]*?\})\s*\r?\n\s*(android\s*\{)",
            lambda m: f"{m.group(1)}\n{props_block}{m.group(2)}",
            text,
            count=1,
        )

    signing_block = (
        "    signingConfigs {\n"
        "        if (hasReleaseSigning) {\n"
        '            create("release") {\n'
        '                keyAlias = keystoreProperties.getProperty("keyAlias")\n'
        '                keyPassword = keystoreProperties.getProperty("keyPassword")\n'
        '                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))\n'
        '                storePassword = keystoreProperties.getProperty("storePassword")\n'
        "            }\n"
        "        }\n"
        "    }\n\n"
    )
    if 'create("release")' not in text:
        text = re.sub(
            r"(\n)([ \t]*buildTypes\s*\{)",
            lambda m: f"\n{signing_block}{m.group(2)}",
            text,
            count=1,
        )

    text = re.sub(
        r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)',
        (
            "signingConfig = if (hasReleaseSigning) {\n"
            '                signingConfigs.getByName("release")\n'
            "            } else {\n"
            '                signingConfigs.getByName("debug")\n'
            "            }"
        ),
        text,
        count=1,
    )
    return text


def patch_updater_dart(text: str) -> str:
    """Keep fork release source (BigSaltyMan) and prefer arm64 APK in updater."""
    text = re.sub(
        r"(static const owner\s*=\s*')[^']+(';)",
        rf"\g<1>{FORK_OWNER}\g<2>",
        text,
    )

    if "name.contains('arm64')" not in text:
        old_block = re.compile(
            r"([ \t]+)downloadUrl = url;\r?\n"
            r"\1size = int\.tryParse\(asset\['size'\]\?\.toString\(\) \?\? ''\) \?\? 0;\r?\n"
            r"\1break;",
            flags=re.MULTILINE,
        )

        def repl(m: re.Match[str]) -> str:
            ind = m.group(1)
            return (
                f"{ind}final assetSize = int.tryParse(asset['size']?.toString() ?? '') ?? 0;\n"
                f"{ind}if (name.contains('arm64')) {{\n"
                f"{ind}  downloadUrl = url;\n"
                f"{ind}  size = assetSize;\n"
                f"{ind}  break;\n"
                f"{ind}}}\n"
                f"{ind}if (downloadUrl.isEmpty) {{\n"
                f"{ind}  downloadUrl = url;\n"
                f"{ind}  size = assetSize;\n"
                f"{ind}}}"
            )

        text = old_block.sub(repl, text, count=1)

    return text


def patch_about_page(text: str) -> str:
    """Ensure fork & upstream repo links appear in AboutPage."""
    if f"https://github.com/{FORK_OWNER}/{FORK_REPO}" in text:
        return text

    fork_rows = (
        "              FrostedListRow(\n"
        "                title: const Text('当前仓库 TiebaFrosted'),\n"
        f"                subtitle: const Text('{FORK_OWNER}/{FORK_REPO} · 新版黄豆表情与自动构建'),\n"
        "                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),\n"
        "                onPressed: () => openExternalUrl(\n"
        "                  context,\n"
        f"                  'https://github.com/{FORK_OWNER}/{FORK_REPO}',\n"
        "                ),\n"
        "              ),\n"
        "              FrostedListRow(\n"
        "                title: const Text('上游工程 TiebaFrosted'),\n"
        "                subtitle: const Text('ashshay/TiebaFrosted · GPL-3.0'),\n"
        "                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),\n"
        "                onPressed: () => openExternalUrl(\n"
        "                  context,\n"
        "                  'https://github.com/ashshay/TiebaFrosted',\n"
        "                ),\n"
        "              ),\n"
    )
    anchor = "              FrostedListRow(\n                title: const Text('源工程 TiebaLite'),"
    if anchor in text:
        text = text.replace(anchor, fork_rows + anchor, 1)
    return text


def patch_updater_test(text: str) -> str:
    """Ensure fork updater unit tests stay present after upstream test merges."""
    extra_tests = ""
    if "优先选择 arm64" not in text:
        extra_tests += (
            "\n    test('同时存在通用包与 arm64 精简包时优先选择 arm64', () {\n"
            "      final info = updateInfoFromRelease(\n"
            "        release(\n"
            "          tag: 'v1.2.0',\n"
            "          assets: [\n"
            "            {\n"
            "              'name': 'TiebaFrosted-1.2.0-release.apk',\n"
            "              'browser_download_url': 'https://example.com/universal.apk',\n"
            "              'size': 57 * 1024 * 1024,\n"
            "            },\n"
            "            {\n"
            "              'name': 'TiebaFrosted-1.2.0-arm64.apk',\n"
            "              'browser_download_url': 'https://example.com/arm64.apk',\n"
            "              'size': 23 * 1024 * 1024,\n"
            "            },\n"
            "          ],\n"
            "        ),\n"
            "      );\n"
            "      expect(info, isNotNull);\n"
            "      expect(info!.downloadUrl, 'https://example.com/arm64.apk');\n"
            "      expect(info.sizeLabel, '23 MB');\n"
            "    });\n"
        )
    if f"更新源指向 {FORK_OWNER} 仓库" not in text:
        extra_tests += (
            f"\n    test('更新源指向 {FORK_OWNER} 仓库', () {{\n"
            f"      expect(FrostedUpdater.owner, '{FORK_OWNER}');\n"
            "      expect(\n"
            "        FrostedUpdater.repoUrl,\n"
            f"        'https://github.com/{FORK_OWNER}/{FORK_REPO}',\n"
            "      );\n"
            "    });\n"
        )
    if extra_tests:
        anchor = "    test('没有 APK 附件时退回 Release 页面'"
        if anchor in text:
            text = text.replace(anchor, extra_tests.lstrip("\n") + "\n" + anchor, 1)
    return text


def verify_fork_invariants(repo: Path) -> list[str]:
    issues: list[str] = []
    emo_dir = repo / "assets/emoticons"
    pngs = list(emo_dir.glob("image_emoticon*.png")) if emo_dir.exists() else []
    if len(pngs) < 127:
        issues.append(f"Expected >=127 bundled emoticon PNGs, found {len(pngs)}")

    for path in (repo / "lib").rglob("*.dart"):
        rel = path.relative_to(repo).as_posix()
        txt = path.read_text(encoding="utf-8")
        if rel == "lib/ui/widgets/remote_image.dart":
            if "Image.asset(" not in txt or "this.assetPath" not in txt:
                issues.append(f"{rel} lost local assetPath rendering in TiebaEmoticonImage")
            continue
        for m in re.finditer(r"TiebaEmoticonImage\(([\s\S]*?)\)", txt):
            if "assetPath:" not in m.group(1):
                issues.append(f"{rel} calls TiebaEmoticonImage without assetPath")

    updater_file = repo / "lib/data/updater.dart"
    if updater_file.exists():
        u_txt = updater_file.read_text(encoding="utf-8")
        if f"static const owner = '{FORK_OWNER}';" not in u_txt:
            issues.append(f"lib/data/updater.dart owner is not '{FORK_OWNER}'")
        if "arm64" not in u_txt:
            issues.append("lib/data/updater.dart lost arm64 APK preference")

    gradle_file = repo / "android/app/build.gradle.kts"
    if gradle_file.exists():
        g_txt = gradle_file.read_text(encoding="utf-8")
        if "key.properties" not in g_txt or 'create("release")' not in g_txt:
            issues.append("android/app/build.gradle.kts lost release signing configuration")

    return issues


def extract_pubspec_version(repo: Path) -> str:
    txt = (repo / "pubspec.yaml").read_text(encoding="utf-8")
    m = re.search(r"^version:\s*([^\s+]+)", txt, flags=re.MULTILINE)
    if not m:
        raise RuntimeError("Could not parse version from pubspec.yaml")
    return m.group(1).strip()


def annotate_release_notes(repo: Path, version: str) -> None:
    notes = repo / f"docs/release-notes-v{version}.md"
    if not notes.exists():
        return
    txt = notes.read_text(encoding="utf-8")

    # Add arm64 slim APK row to installation table if upstream only listed universal APK
    arm64_name = f"TiebaFrosted-{version}-arm64.apk"
    universal_row = f"| `TiebaFrosted-{version}-release.apk` |"
    if arm64_name not in txt and universal_row in txt:
        arm64_row = (
            f"| `{arm64_name}` | **推荐** · 主流现代安卓手机（`arm64-v8a` 精简包，体积约通用包一半） |\n"
        )
        txt = txt.replace(universal_row, arm64_row + universal_row, 1)

    # Replace upstream debug-signing notice with fork fixed release signing note
    txt = txt.replace(
        "- 本包使用 debug 签名，仅供测试；正式分发请自行签名",
        "- 本分支使用固定 Release 密钥签名，支持覆盖升级保留数据（从旧临时 debug 包切换时需先卸载一次）",
    )

    if "assets/emoticons/" not in txt and "新版高清贴吧黄豆" not in txt:
        addition = (
            "\n### 本分支附加改动\n\n"
            "- 保留全部 127 个内置新版高清贴吧黄豆及移动端默认表情（`assets/emoticons/`），离线秒开清晰渲染。\n"
            f"- 同时构建 `{arm64_name}` 精简包与通用包，并使用固定 Release 签名支持直接覆盖升级。\n"
            f"- 应用内「检查更新」指向 `{FORK_OWNER}/{FORK_REPO}` 并优先下载 `arm64` 精简包。\n"
            "- 由 GitHub Actions 自动同步上游并构建发布。\n"
        )
        marker = "\n## 开源许可"
        if marker in txt:
            txt = txt.replace(marker, addition + marker, 1)
        else:
            txt = txt.rstrip() + "\n" + addition

    notes.write_text(txt, encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--upstream-url", default=UPSTREAM_URL)
    parser.add_argument("--upstream-branch", default=UPSTREAM_BRANCH)
    parser.add_argument("--force-release", action="store_true")
    parser.add_argument("--no-commit", action="store_true")
    args = parser.parse_args()

    repo = Path.cwd()

    # 1. Configure upstream remote and fetch latest branch without tags
    remotes = run(["git", "remote"]).stdout.split()
    if "upstream" not in remotes:
        run(["git", "remote", "add", "upstream", args.upstream_url])
    else:
        run(["git", "remote", "set-url", "upstream", args.upstream_url])

    print(f"Fetching {args.upstream_url} ({args.upstream_branch})...")
    run(["git", "fetch", "upstream", args.upstream_branch, "--no-tags"])

    ahead = int(
        run(["git", "rev-list", "--count", f"HEAD..upstream/{args.upstream_branch}"]).stdout.strip()
    )
    print(f"Upstream commits ahead of HEAD: {ahead}")

    current_version = extract_pubspec_version(repo)
    current_tag = f"v{current_version}"

    if ahead == 0:
        print("Already up to date with upstream.")
        write_github_output(
            {
                "updated": "false",
                "commit_count": "0",
                "version": current_version,
                "tag": current_tag,
                "should_release": "true" if args.force_release else "false",
                "upstream_log": "",
            }
        )
        return 0

    upstream_log = run(
        ["git", "log", "--oneline", f"HEAD..upstream/{args.upstream_branch}"]
    ).stdout.strip()
    print("New upstream commits:\n" + upstream_log)

    # 2. Merge upstream/main without auto-committing
    merge_res = run(
        ["git", "merge", f"upstream/{args.upstream_branch}", "--no-commit", "--no-ff"],
        check=False,
    )
    print(merge_res.stdout)
    if merge_res.stderr:
        print(merge_res.stderr, file=sys.stderr)

    # 3. Auto-resolve known predictable conflicts
    unmerged = [
        line.strip()
        for line in run(["git", "diff", "--name-only", "--diff-filter=U"]).stdout.splitlines()
        if line.strip()
    ]
    print("Initial conflicted files:", unmerged)

    for rel in list(unmerged):
        path = repo / rel
        if rel == "pubspec.yaml":
            upstream_txt = run(
                ["git", "show", f"upstream/{args.upstream_branch}:pubspec.yaml"]
            ).stdout
            path.write_text(patch_pubspec_yaml(upstream_txt), encoding="utf-8")
            run(["git", "add", rel])
        elif rel == "pubspec.lock":
            run(["git", "checkout", "--theirs", rel])
            path.write_text(patch_pubspec_lock(path.read_text(encoding="utf-8")), encoding="utf-8")
            run(["git", "add", rel])
        elif rel == "analysis_options.yaml":
            run(["git", "checkout", "--theirs", rel])
            path.write_text(
                patch_analysis_options(path.read_text(encoding="utf-8")),
                encoding="utf-8",
            )
            run(["git", "add", rel])
        elif rel == "THIRD-PARTY-NOTICES.md":
            run(["git", "checkout", "--theirs", rel])
            path.write_text(
                patch_third_party_notices(path.read_text(encoding="utf-8")),
                encoding="utf-8",
            )
            run(["git", "add", rel])
        elif rel == "android/settings.gradle.kts":
            run(["git", "checkout", "--theirs", rel])
            sync_android_gradle_versions(repo)
            run(["git", "add", rel])
        elif rel == "android/app/build.gradle.kts":
            run(["git", "checkout", "--theirs", rel])
            patched = patch_app_build_gradle(path.read_text(encoding="utf-8"))
            if "hasReleaseSigning" in patched:
                path.write_text(patched, encoding="utf-8")
                run(["git", "add", rel])
        elif rel == "lib/data/updater.dart":
            run(["git", "checkout", "--theirs", rel])
            patched = patch_updater_dart(path.read_text(encoding="utf-8"))
            if f"static const owner = '{FORK_OWNER}';" in patched and "arm64" in patched:
                path.write_text(patched, encoding="utf-8")
                run(["git", "add", rel])
        elif rel == "lib/ui/pages/about_page.dart":
            run(["git", "checkout", "--theirs", rel])
            patched = patch_about_page(path.read_text(encoding="utf-8"))
            if f"https://github.com/{FORK_OWNER}/{FORK_REPO}" in patched:
                path.write_text(patched, encoding="utf-8")
                run(["git", "add", rel])
        elif rel == "test/updater_test.dart":
            run(["git", "checkout", "--theirs", rel])
            patched = patch_updater_test(path.read_text(encoding="utf-8"))
            path.write_text(patched, encoding="utf-8")
            run(["git", "add", rel])
        elif rel.startswith("docs/release-notes-") and rel.endswith(".md"):
            run(["git", "checkout", "--theirs", rel])
            run(["git", "add", rel])
        elif rel in {"lib/ui/widgets/post_tile.dart", "lib/ui/widgets/rich_text.dart"}:
            # Take upstream layout updates and re-inject bundled emoticon assetPath
            run(["git", "checkout", "--theirs", rel])
            patched = patch_emoticon_callsites(path.read_text(encoding="utf-8"))
            if "assetPath:" in patched:
                path.write_text(patched, encoding="utf-8")
                run(["git", "add", rel])

    # 4. Prevent upstream from adding/modifying .github/workflows (GITHUB_TOKEN cannot push workflow edits)
    wf_changes = run(["git", "status", "--porcelain", ".github/workflows"]).stdout.splitlines()
    for line in wf_changes:
        status = line[:2]
        wf_path = line[3:].strip()
        if not wf_path:
            continue
        if "A" in status or "?" in status:
            run(["git", "rm", "-rf", "--ignore-unmatch", wf_path], check=False)
        else:
            run(["git", "checkout", "HEAD", "--", wf_path], check=False)

    # 5. Check if any unresolved conflicts remain
    remaining = [
        line.strip()
        for line in run(["git", "diff", "--name-only", "--diff-filter=U"]).stdout.splitlines()
        if line.strip()
    ]
    if remaining:
        emit_error(
            "Upstream merge conflict requires manual resolution",
            f"Unresolved conflicts in: {', '.join(remaining)}",
        )
        run(["git", "merge", "--abort"], check=False)
        return 1

    # 6. Always enforce fork invariants even on cleanly auto-merged files
    pubspec_path = repo / "pubspec.yaml"
    pubspec_path.write_text(
        patch_pubspec_yaml(pubspec_path.read_text(encoding="utf-8")),
        encoding="utf-8",
    )
    lock_path = repo / "pubspec.lock"
    if lock_path.exists():
        lock_path.write_text(
            patch_pubspec_lock(lock_path.read_text(encoding="utf-8")),
            encoding="utf-8",
        )
    ao_path = repo / "analysis_options.yaml"
    if ao_path.exists():
        ao_path.write_text(
            patch_analysis_options(ao_path.read_text(encoding="utf-8")),
            encoding="utf-8",
        )
    sync_android_gradle_versions(repo)

    for rel, patcher in (
        ("android/app/build.gradle.kts", patch_app_build_gradle),
        ("lib/data/updater.dart", patch_updater_dart),
        ("lib/ui/pages/about_page.dart", patch_about_page),
        ("test/updater_test.dart", patch_updater_test),
        ("lib/ui/widgets/post_tile.dart", patch_emoticon_callsites),
        ("lib/ui/widgets/rich_text.dart", patch_emoticon_callsites),
    ):
        p = repo / rel
        if p.exists():
            orig = p.read_text(encoding="utf-8")
            patched = patcher(orig)
            if patched != orig:
                p.write_text(patched, encoding="utf-8")

    # 7. Verify fork invariants
    issues = verify_fork_invariants(repo)
    if issues:
        emit_error("Fork invariant check failed", "; ".join(issues))
        run(["git", "merge", "--abort"], check=False)
        return 1

    new_version = extract_pubspec_version(repo)
    new_tag = f"v{new_version}"
    annotate_release_notes(repo, new_version)

    # 8. Check whether origin already has this release tag
    remote_tags = run(
        ["git", "ls-remote", "--tags", "origin", f"refs/tags/{new_tag}"],
        check=False,
    ).stdout.strip()
    tag_exists = bool(remote_tags)
    should_release = (not tag_exists) or args.force_release

    run(["git", "add", "-A"])

    if not args.no_commit:
        msg = (
            f"chore: sync upstream {new_tag} while preserving new-style yellow-bean emoticons\n\n"
            f"Merged commits:\n{upstream_log}"
        )
        run(["git", "commit", "-m", msg])

    print(
        f"Sync merged successfully: version={new_version}, tag={new_tag}, "
        f"tag_exists={tag_exists}, should_release={should_release}"
    )
    write_github_output(
        {
            "updated": "true",
            "commit_count": str(ahead),
            "version": new_version,
            "tag": new_tag,
            "should_release": "true" if should_release else "false",
            "upstream_log": upstream_log,
        }
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
