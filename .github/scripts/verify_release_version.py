#!/usr/bin/env python3
"""Strict release version and branch-ancestry gate for BluePill releases."""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import Callable

SEMVER_TAG_RE = re.compile(r"^v([0-9]+)\.([0-9]+)\.([0-9]+)$")


def parse_semver_tag(tag: str) -> tuple[int, int, int] | None:
    """Parse a strict vX.Y.Z semver tag into a numeric tuple, or None if invalid."""
    match = SEMVER_TAG_RE.fullmatch(tag.strip())
    if not match:
        return None
    return (int(match.group(1)), int(match.group(2)), int(match.group(3)))


def run_git(repo_root: Path, *args: str) -> subprocess.CompletedProcess[str]:
    """Run a git command inside repo_root and return the completed process."""
    return subprocess.run(
        ["git", "-C", str(repo_root), *args],
        capture_output=True,
        text=True,
        check=False,
    )


def resolve_tag(cli_tag: str | None) -> str:
    """Resolve release tag from CLI argument or GitHub tag ref environment."""
    if cli_tag is not None:
        tag = cli_tag.strip()
        if not tag:
            raise ValueError("Release tag cannot be empty.")
        return tag

    github_ref = os.environ.get("GITHUB_REF", "").strip()
    if github_ref.startswith("refs/tags/"):
        return github_ref[len("refs/tags/") :]

    ref_name = os.environ.get("GITHUB_REF_NAME", "").strip()
    if github_ref:
        raise ValueError(
            f"Release workflow must run against a refs/tags/vX.Y.Z tag (got GITHUB_REF='{github_ref}')."
        )
    if ref_name:
        return ref_name
    raise ValueError("No release tag specified via --tag or GITHUB_REF.")


def check_main_ancestry(
    repo_root: Path,
    tag: str,
    commit_ref: str | None,
    main_ref: str,
) -> list[str]:
    """Ensure the target commit is resolved, matches the tag if present, and is reachable from main_ref."""
    errors: list[str] = []

    target_spec = commit_ref if commit_ref is not None else "HEAD"
    rev_target = run_git(repo_root, "rev-parse", "--verify", f"{target_spec}^{{commit}}")
    if rev_target.returncode != 0:
        return [f"Could not resolve target commit '{target_spec}': {rev_target.stderr.strip()}"]
    target_sha = rev_target.stdout.strip()

    if commit_ref is None:
        tag_rev = run_git(repo_root, "rev-parse", "--verify", f"refs/tags/{tag}^{{commit}}")
        if tag_rev.returncode == 0:
            tag_sha = tag_rev.stdout.strip()
            if tag_sha != target_sha:
                errors.append(
                    f"Checked-out HEAD ({target_sha[:12]}) does not match refs/tags/{tag} ({tag_sha[:12]})."
                )

    rev_main = run_git(repo_root, "rev-parse", "--verify", f"{main_ref}^{{commit}}")
    if rev_main.returncode != 0:
        errors.append(
            f"Could not resolve main branch ref '{main_ref}': {rev_main.stderr.strip()}"
        )
        return errors
    main_sha = rev_main.stdout.strip()

    ancestry = run_git(repo_root, "merge-base", "--is-ancestor", target_sha, main_sha)
    if ancestry.returncode != 0:
        errors.append(
            f"Commit {target_sha[:12]} ({target_spec}) is NOT reachable from {main_ref} ({main_sha[:12]}). "
            "Releases must only be cut from commits merged into main."
        )
    return errors


def check_monotonic_version(
    repo_root: Path,
    tag: str,
    target_ver: tuple[int, int, int],
    *,
    allow_rerelease: bool,
    event_name: str,
    event_created: str,
) -> list[str]:
    """Ensure the release tag is strictly newer than existing v* tags unless workflow_dispatch allow_rerelease is true."""
    errors: list[str] = []

    if allow_rerelease and event_name != "workflow_dispatch":
        return [
            f"--allow-rerelease is only permitted for workflow_dispatch events (got '{event_name}')."
        ]

    tag_list = run_git(repo_root, "tag", "-l", "v*")
    if tag_list.returncode != 0:
        return [f"Failed to list existing git tags: {tag_list.stderr.strip()}"]

    existing_tags = [line.strip() for line in tag_list.stdout.splitlines() if line.strip()]
    parsed_existing: list[tuple[tuple[int, int, int], str]] = []
    for existing in existing_tags:
        parsed = parse_semver_tag(existing)
        if parsed is not None:
            parsed_existing.append((parsed, existing))

    if allow_rerelease:
        if tag not in existing_tags:
            errors.append(
                f"allow_rerelease was set, but tag '{tag}' does not exist in git tags."
            )
        return errors

    if event_name == "push" and event_created.lower() == "false":
        errors.append(
            f"Tag '{tag}' appears to have been force-updated on push; "
            "use workflow_dispatch with allow_rerelease=true for legitimate retries."
        )
        return errors

    # On a tag push event, the newly pushed tag is already in git tag -l.
    # On workflow_dispatch without allow_rerelease, compare against all existing tags
    # (including `tag` itself) so re-running an already-tagged release requires allow_rerelease=true.
    compare_tags = [
        (ver, name)
        for ver, name in parsed_existing
        if not (event_name == "push" and name == tag)
    ]

    if compare_tags:
        max_ver, max_name = max(compare_tags, key=lambda item: item[0])
        if target_ver <= max_ver:
            errors.append(
                f"Release tag '{tag}' is not strictly greater than existing tag '{max_name}'. "
                "Bump to a new version or use workflow_dispatch with allow_rerelease=true."
            )
    return errors


def _read_text(repo_root: Path, rel_path: str) -> tuple[str | None, str | None]:
    path = repo_root / rel_path
    if not path.is_file():
        return None, f"Missing required versioned file: {rel_path}"
    return path.read_text(encoding="utf-8"), None


def _check_all_matches(
    text: str,
    rel_path: str,
    label: str,
    pattern: str,
    expected: str,
    *,
    min_matches: int = 1,
    flags: int = 0,
) -> list[str]:
    matches = list(re.finditer(pattern, text, flags))
    if len(matches) < min_matches:
        return [
            f"{rel_path}: expected at least {min_matches} match(es) for {label}, found {len(matches)}."
        ]
    errors: list[str] = []
    for match in matches:
        for group_idx in range(1, len(match.groups()) + 1):
            found = match.group(group_idx)
            if found != expected:
                errors.append(
                    f"{rel_path}: {label} has '{found}', expected '{expected}'."
                )
    return errors


def check_version_parity(repo_root: Path, expected: str) -> list[str]:
    """Verify strict version parity across all 12 versioned files and CHANGELOG.md."""
    errors: list[str] = []

    checks: list[tuple[str, Callable[[str, str], list[str]]]] = [
        (
            "CMakeLists.txt",
            lambda txt, p: _check_all_matches(
                txt,
                p,
                "project(bluepill VERSION ...)",
                r"^\s*project\s*\(\s*bluepill\s+VERSION\s+([0-9]+\.[0-9]+\.[0-9]+)\b",
                expected,
                flags=re.MULTILINE,
            ),
        ),
        (
            "imsg.pro",
            lambda txt, p: _check_all_matches(
                txt,
                p,
                "VERSION",
                r"^\s*VERSION\s*=\s*([0-9]+\.[0-9]+\.[0-9]+)\s*$",
                expected,
                flags=re.MULTILINE,
            ),
        ),
        (
            "src/main.cpp",
            lambda txt, p: (
                _check_all_matches(
                    txt,
                    p,
                    "CLI banner version",
                    r'"bluepill ([0-9]+\.[0-9]+\.[0-9]+) \(imsg compatible\)',
                    expected,
                    min_matches=2,
                )
                + _check_all_matches(
                    txt,
                    p,
                    "QCoreApplication/QApplication setApplicationVersion",
                    r'app\.setApplicationVersion\(QStringLiteral\("([0-9]+\.[0-9]+\.[0-9]+)"\)\)',
                    expected,
                    min_matches=2,
                )
            ),
        ),
        (
            "src/Main.qml",
            lambda txt, p: (
                _check_all_matches(
                    txt,
                    p,
                    "settingsHeaderVersionText fallback",
                    r'objectName:\s*"settingsHeaderVersionText"[\s\S]{0,200}?text:\s*"v"\s*\+\s*\(Qt\.application\.version\s*\|\|\s*"([0-9]+\.[0-9]+\.[0-9]+)"\)',
                    expected,
                )
                + _check_all_matches(
                    txt,
                    p,
                    "settings header tooltip fallback",
                    r'\("BluePill v"\s*\+\s*\(Qt\.application\.version\s*\|\|\s*"([0-9]+\.[0-9]+\.[0-9]+)"\)',
                    expected,
                    min_matches=2,
                )
                + _check_all_matches(
                    txt,
                    p,
                    "client update status fallback",
                    r'clientUpdateAvailable\s*\?\s*\("v"\s*\+\s*\(Qt\.application\.version\s*\|\|\s*"([0-9]+\.[0-9]+\.[0-9]+)"\)',
                    expected,
                )
                + _check_all_matches(
                    txt,
                    p,
                    "up-to-date status fallback",
                    r'i18n\.tr\("Up to date \(v%1\)"\)\.arg\(Qt\.application\.version\s*\|\|\s*"([0-9]+\.[0-9]+\.[0-9]+)"\)',
                    expected,
                )
            ),
        ),
        (
            "server/bluepill_server.py",
            lambda txt, p: (
                _check_all_matches(
                    txt,
                    p,
                    "VERSION constant",
                    r'^VERSION\s*=\s*"([0-9]+\.[0-9]+\.[0-9]+)"\s*$',
                    expected,
                    flags=re.MULTILINE,
                )
                + _check_all_matches(
                    txt,
                    p,
                    "Web UI pill badge",
                    r'<span class="pill pill-blue">v([0-9]+\.[0-9]+\.[0-9]+)</span>',
                    expected,
                )
            ),
        ),
        (
            "Formula/bluepill.rb",
            lambda txt, p: (
                _check_all_matches(
                    txt,
                    p,
                    "source archive url",
                    r'url\s+"https://github\.com/nertwork/bluepill/archive/refs/tags/v([0-9]+\.[0-9]+\.[0-9]+)\.tar\.gz"',
                    expected,
                )
                + _check_all_matches(
                    txt,
                    p,
                    "formula version",
                    r'^\s*version\s+"([0-9]+\.[0-9]+\.[0-9]+)"\s*$',
                    expected,
                    flags=re.MULTILINE,
                )
                + _check_all_matches(
                    txt,
                    p,
                    "bottle root_url",
                    r'root_url\s+"https://github\.com/nertwork/bluepill/releases/download/v([0-9]+\.[0-9]+\.[0-9]+)"',
                    expected,
                )
                + _check_all_matches(
                    txt,
                    p,
                    "formula test assert_match",
                    r'assert_match\s+"bluepill-server ([0-9]+\.[0-9]+\.[0-9]+)"',
                    expected,
                )
            ),
        ),
        (
            "installer/bluepill.iss",
            lambda txt, p: _check_all_matches(
                txt,
                p,
                "AppVersion define",
                r'^\s*#define\s+AppVersion\s+"([0-9]+\.[0-9]+\.[0-9]+)"\s*$',
                expected,
                flags=re.MULTILINE,
            ),
        ),
        (
            "packaging/bluepill.spec",
            lambda txt, p: _check_all_matches(
                txt,
                p,
                "RPM Version fallback",
                r'^Version:\s*%\{\?_version:%\{_version\}\}%\{\!\?_version:([0-9]+\.[0-9]+\.[0-9]+)\}\s*$',
                expected,
                flags=re.MULTILINE,
            ),
        ),
        (
            "pkgbuild/PKGBUILD",
            lambda txt, p: _check_all_matches(
                txt,
                p,
                "pkgver",
                r"^pkgver=([0-9]+\.[0-9]+\.[0-9]+)\s*$",
                expected,
                flags=re.MULTILINE,
            ),
        ),
        (
            "pkgbuild/PKGBUILD.aur",
            lambda txt, p: _check_all_matches(
                txt,
                p,
                "pkgver",
                r"^pkgver=([0-9]+\.[0-9]+\.[0-9]+)\s*$",
                expected,
                flags=re.MULTILINE,
            ),
        ),
        (
            "pkgbuild/PKGBUILD.bin",
            lambda txt, p: _check_all_matches(
                txt,
                p,
                "pkgver",
                r"^pkgver=([0-9]+\.[0-9]+\.[0-9]+)\s*$",
                expected,
                flags=re.MULTILINE,
            ),
        ),
        (
            "pkgbuild/.SRCINFO",
            lambda txt, p: (
                _check_all_matches(
                    txt,
                    p,
                    ".SRCINFO pkgver",
                    r"^\tpkgver\s*=\s*([0-9]+\.[0-9]+\.[0-9]+)\s*$",
                    expected,
                    flags=re.MULTILINE,
                )
                + _check_all_matches(
                    txt,
                    p,
                    ".SRCINFO source archive",
                    r"^\tsource\s*=\s*bluepill-([0-9]+\.[0-9]+\.[0-9]+)\.tar\.gz::https://github\.com/nertwork/bluepill/archive/refs/tags/v([0-9]+\.[0-9]+\.[0-9]+)\.tar\.gz\s*$",
                    expected,
                    flags=re.MULTILINE,
                )
            ),
        ),
        (
            "CHANGELOG.md",
            lambda txt, p: (
                []
                if re.search(
                    rf"^## \[{re.escape(expected)}\](?:\s|$)",
                    txt,
                    flags=re.MULTILINE,
                )
                else [f"{p}: missing '## [{expected}]' changelog heading."]
            ),
        ),
    ]

    for rel_path, validator in checks:
        text, read_err = _read_text(repo_root, rel_path)
        if read_err is not None or text is None:
            errors.append(read_err or f"Failed to read {rel_path}")
            continue
        errors.extend(validator(text, rel_path))

    return errors


def write_github_outputs(output_path: str | None, tag: str, version: str) -> None:
    """Write tag and version outputs to GITHUB_OUTPUT if configured."""
    if not output_path:
        return
    with open(output_path, "a", encoding="utf-8") as fh:
        fh.write(f"tag={tag}\n")
        fh.write(f"version={version}\n")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Verify strict full-semver release tag, main-branch ancestry, monotonic version, and file parity."
    )
    parser.add_argument(
        "--tag",
        default=None,
        help="Release tag to verify (e.g. v1.2.18). Defaults to GITHUB_REF when it is a tag ref.",
    )
    parser.add_argument(
        "--repo-root",
        default=str(Path(__file__).resolve().parents[2]),
        help="Path to the repository root.",
    )
    parser.add_argument(
        "--main-ref",
        default="origin/main",
        help="Main branch ref that the released commit must be reachable from (default: origin/main).",
    )
    parser.add_argument(
        "--commit",
        default=None,
        help="Commit ref to verify for main-branch ancestry (default: HEAD).",
    )
    parser.add_argument(
        "--allow-rerelease",
        action="store_true",
        help="Allow retrying an already-tagged release (valid only for workflow_dispatch).",
    )
    parser.add_argument(
        "--event-name",
        default=os.environ.get("GITHUB_EVENT_NAME", "push"),
        help="GitHub event name (default: GITHUB_EVENT_NAME or 'push').",
    )
    parser.add_argument(
        "--github-output",
        default=os.environ.get("GITHUB_OUTPUT", ""),
        help="Optional GITHUB_OUTPUT file path for tag and version outputs.",
    )
    args = parser.parse_args(argv)

    repo_root = Path(args.repo_root).resolve()

    try:
        tag = resolve_tag(args.tag)
    except ValueError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    parsed_ver = parse_semver_tag(tag)
    if parsed_ver is None:
        print(
            f"ERROR: Release tag '{tag}' does not match strict full semver format '^v[0-9]+\\.[0-9]+\\.[0-9]+$'.",
            file=sys.stderr,
        )
        return 1

    version = ".".join(str(part) for part in parsed_ver)
    failures: list[str] = []

    failures.extend(check_main_ancestry(repo_root, tag, args.commit, args.main_ref))
    failures.extend(
        check_monotonic_version(
            repo_root,
            tag,
            parsed_ver,
            allow_rerelease=args.allow_rerelease,
            event_name=args.event_name,
            event_created=os.environ.get("GITHUB_EVENT_CREATED", ""),
        )
    )
    failures.extend(check_version_parity(repo_root, version))

    if failures:
        print(f"Release gate FAILED for {tag}:", file=sys.stderr)
        for item in failures:
            print(f"  - {item}", file=sys.stderr)
        return 1

    write_github_outputs(args.github_output or None, tag, version)
    print(
        f"Release gate PASSED: tag={tag} version={version} "
        f"(main_ref={args.main_ref}, allow_rerelease={args.allow_rerelease})."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
