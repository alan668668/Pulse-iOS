"""Run on a Mac with Xcode. Pass --signed after configuring development signing."""
import argparse
import plistlib
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parent
parser = argparse.ArgumentParser()
parser.add_argument("--signed", action="store_true")
signed = parser.parse_args().signed
run = subprocess.check_call
with tempfile.TemporaryDirectory() as temp:
    staging = Path(temp)
    product = staging / "products"
    test = str(staging / "node-test")
    run(["xcrun", "--sdk", "macosx", "swiftc", "-DIMPORT_TESTS",
         str(root / "Pulse/Nodes.swift"), str(root / "Pulse/AnyTLS.swift"),
         str(root / "Pulse/Platforms.swift"), str(root / "Pulse/Diagnostics.swift"),
         str(root / "Pulse/Insights.swift"), str(root / "Pulse/DNSLog.swift"),
         str(root / "Pulse/WiFiDevices.swift"), str(root / "Tests/NodeTests.swift"), "-o", test])
    run([test])
    command = ["xcodebuild", "-project", str(root / "Pulse.xcodeproj"),
               "-target", "Pulse", "-configuration", "Release", "-sdk", "iphoneos",
               "ARCHS=arm64", "ONLY_ACTIVE_ARCH=NO", "SYMROOT=" + str(staging / "build"),
               "OBJROOT=" + str(staging / "obj"), "CONFIGURATION_BUILD_DIR=" + str(product)]
    command += ["-allowProvisioningUpdates"] if signed else ["CODE_SIGNING_ALLOWED=NO"]
    run(command + ["build"])
    app = product / "Pulse.app"
    info = plistlib.loads((app / "Info.plist").read_bytes())
    if info["CFBundleSupportedPlatforms"] != ["iPhoneOS"]:
        raise RuntimeError("Expected a device build")
    services = plistlib.loads((root / "Pulse/Info.plist").read_bytes())["NSBonjourServices"]
    if info.get("NSBonjourServices") != services or not info.get("NSLocalNetworkUsageDescription"):
        raise RuntimeError("Missing local network privacy settings")
    run(["lipo", str(app / info["CFBundleExecutable"]), "-verify_arch", "arm64"])
    if signed:
        if not (app / "embedded.mobileprovision").is_file():
            raise RuntimeError("Missing device provisioning profile")
        run(["codesign", "--verify", "--strict", str(app)])
    payload = staging / "Payload"
    payload.mkdir()
    app.rename(payload / app.name)
    archive = staging / "Pulse.ipa"
    run(["ditto", "-c", "-k", "--keepParent", str(payload), str(archive)])
    run(["unzip", "-tq", str(archive)])
    output = root / ("Pulse-Development.ipa" if signed else "Pulse-Unsigned.ipa")
    output.write_bytes(archive.read_bytes())
    print(output)
