"""Verify the expanded GlobalSend Mac App Store payload, including SwiftPM resources."""

import hashlib
import plistlib
import subprocess
import sys
import tempfile
from pathlib import Path


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def run(*args):
    result = subprocess.run(args, capture_output=True)
    require(result.returncode == 0, f"{args[0]} failed for {Path(args[-1]).name}")
    return result.stdout


def certificate(bundle):
    with tempfile.TemporaryDirectory(dir="/private/tmp") as temp:
        prefix = Path(temp) / "cert"
        run("codesign", "-d", f"--extract-certificates={prefix}", bundle)
        return (Path(temp) / "cert0").read_bytes()


def verify(app):
    root = app / "Contents"
    info = plistlib.loads((root / "Info.plist").read_bytes())
    require(info["CFBundleIdentifier"] == "one.jeero.globalsend", "Wrong application")
    require(info.get("LSApplicationCategoryType") == "public.app-category.utilities",
            "Missing or incorrect Mac App Store category")
    for path in [app, *app.rglob("*")]:
        if not path.is_symlink():
            mask = 0o005 if path.is_dir() else 0o004
            require(path.stat().st_mode & mask == mask,
                    f"Restricted path: {path.relative_to(app)}")

    run("codesign", "--verify", "--deep", "--strict", app)
    profile = plistlib.loads(run("security", "cms", "-D", "-i", root / "embedded.provisionprofile"))
    leaf = certificate(app)
    require(leaf in profile["DeveloperCertificates"] and not profile.get("ProvisionedDevices")
            and not profile.get("ProvisionsAllDevices"), "Expected a Mac App Store profile")
    for framework in (root / "Frameworks").glob("*.framework"):
        require(certificate(framework) == leaf, f"Different signer: {framework.name}")

    # Deep verification alone accepts a development signature on packaged data.
    seals = plistlib.loads((root / "_CodeSignature/CodeResources").read_bytes())["files2"]
    resources = root / "Resources"
    expected = {
        "connectivity_plus_connectivity_plus.bundle",
        "file_selector_macos_file_selector_macos.bundle",
        "mobile_scanner_mobile_scanner.bundle",
    }
    bundles = sorted(resources.rglob("*.bundle"))
    paths = {str(p.relative_to(resources)) for p in bundles}
    require(paths == expected, f"Privacy bundles changed: {sorted(paths ^ expected)}")
    mismatches = []
    for bundle in bundles:
        require(not bundle.is_symlink(), f"Unexpected bundle link: {bundle.name}")
        contents = bundle / "Contents"
        metadata = contents / "Info.plist"
        privacy = contents / "Resources/PrivacyInfo.xcprivacy"
        if (contents / "_CodeSignature").exists():
            run("codesign", "--verify", "--strict", bundle)
            if certificate(bundle) != leaf:
                mismatches.append(bundle.name)
        else:
            # Only accept unsigned bundles containing exactly the two sealed plists.
            files = {p for p in bundle.rglob("*") if p.is_symlink() or not p.is_dir()}
            require(files == {metadata, privacy} and "CFBundleExecutable" not in
                    plistlib.loads(metadata.read_bytes()), f"Unexpected unsigned bundle: {bundle.name}")
        for path in (metadata, privacy):
            data = path.read_bytes()
            require(isinstance(plistlib.loads(data), dict), f"Invalid plist: {bundle.name}")
            seal = seals.get(str(path.relative_to(root)), {}).get("hash2")
            require(seal == hashlib.sha256(data).digest(), f"Unsealed resource: {bundle.name}")
    require(not mismatches, f"ITMS-90284 signing mismatch: {', '.join(sorted(mismatches))}")
    print(f"Verified GlobalSend {info['CFBundleShortVersionString']} ({info['CFBundleVersion']})"
          f" and {len(bundles)} resource bundles")


if __name__ == "__main__":
    require(len(sys.argv) == 2, "Usage: python3 tool/verify_macos_store.py <expanded GlobalSend.app>")
    verify(Path(sys.argv[1]).resolve(strict=True))
