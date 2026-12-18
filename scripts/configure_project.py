"""Generate the small Xcode project containing only public file access APIs."""
from pathlib import Path
import hashlib
import json
import plistlib

ROOT = Path(__file__).resolve().parents[1]


def identifier(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()[:24].upper()


def main() -> None:
    files = sorted((ROOT / "ThreeOneOSFive").rglob("*.swift"))
    files += [ROOT / "ThreeOneOSFive/Vitvang/VitvangR8.payload"]
    objects = []
    sources, resources, refs = [], [], []
    for path in files:
        relative = path.relative_to(ROOT).as_posix()
        ref, build = identifier(relative), identifier(relative + ":build")
        kind = "sourcecode.swift" if path.suffix == ".swift" else "file"
        objects += [f'{ref} = {{isa = PBXFileReference; lastKnownFileType = {kind}; path = "{relative}"; sourceTree = SOURCE_ROOT; }};',
                    f'{build} = {{isa = PBXBuildFile; fileRef = {ref}; }};']
        refs.append(ref)
        if path.suffix == ".swift":
            sources.append(build)
    ids = {name: identifier("ipavitvang:" + name) for name in [
        "project", "group", "products", "app", "target", "sources", "resources", "frameworks",
        "projectconfig", "targetconfig", "pdebug", "prelease", "tdebug", "trelease", "payload"]}
    def add(name, fields):
        objects.append(f'{ids[name]} = {{{fields}}};')
    add("app", 'isa = PBXFileReference; explicitFileType = wrapper.application; path = ipavitvang.app; sourceTree = BUILT_PRODUCTS_DIR;')
    add("products", f'isa = PBXGroup; name = Products; children = ({ids["app"]},); sourceTree = "<group>";')
    add("group", f'isa = PBXGroup; children = ({",".join(refs + [ids["products"]])},); sourceTree = "<group>";')
    for name, phase, buildfiles in [("sources", "PBXSourcesBuildPhase", sources), ("resources", "PBXResourcesBuildPhase", resources), ("frameworks", "PBXFrameworksBuildPhase", [])]:
        add(name, f'isa = {phase}; buildActionMask = 2147483647; files = ({",".join(buildfiles)}); runOnlyForDeploymentPostprocessing = 0;')
    # Xcode sniffs this binary plist even with a custom extension and rewrites
    # metadata through CopyPlistFile. Copy it verbatim in both CI and Xcode Run.
    source_payload = '$(SRCROOT)/ThreeOneOSFive/Vitvang/VitvangR8.payload'
    output_payload = '$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/VitvangR8.payload'
    shell = 'set -eu\nmkdir -p "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"\ncp -p "$SRCROOT/ThreeOneOSFive/Vitvang/VitvangR8.payload" "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/VitvangR8.payload"\n'
    add("payload", f'''isa = PBXShellScriptBuildPhase; buildActionMask = 2147483647;
        files = (); inputPaths = ("{source_payload}",); outputPaths = ("{output_payload}",);
        name = "Copy original R8 payload"; runOnlyForDeploymentPostprocessing = 0;
        shellPath = /bin/sh; shellScript = {json.dumps(shell)};''')
    project_settings = 'CLANG_ENABLE_MODULES = YES; CLANG_ENABLE_OBJC_ARC = YES; SDKROOT = iphoneos; IPHONEOS_DEPLOYMENT_TARGET = 17.0;'
    target_settings = '''CODE_SIGN_STYLE = Automatic; GENERATE_INFOPLIST_FILE = NO;
        INFOPLIST_FILE = ThreeOneOSFive/Info.plist; PRODUCT_BUNDLE_IDENTIFIER = com.vitduck.ipavitvang;
        PRODUCT_NAME = ipavitvang; SWIFT_VERSION = 5.0; TARGETED_DEVICE_FAMILY = "1,2";
        SUPPORTED_PLATFORMS = "iphoneos iphonesimulator"; ENABLE_PREVIEWS = YES;'''
    for prefix, settings in [("p", project_settings), ("t", target_settings)]:
        for mode in ["debug", "release"]:
            extra = 'SWIFT_OPTIMIZATION_LEVEL = "-Onone"; DEBUG_INFORMATION_FORMAT = dwarf;' if mode == "debug" else 'SWIFT_OPTIMIZATION_LEVEL = "-O"; DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";'
            add(prefix + mode, f'isa = XCBuildConfiguration; name = {mode.title()}; buildSettings = {{{settings}{extra}}};')
    for name, prefix in [("projectconfig", "p"), ("targetconfig", "t")]:
        add(name, f'isa = XCConfigurationList; buildConfigurations = ({ids[prefix+"debug"]},{ids[prefix+"release"]},); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
    add("target", f'''isa = PBXNativeTarget; name = ipavitvang; productName = ipavitvang;
        productReference = {ids["app"]}; productType = "com.apple.product-type.application";
        buildConfigurationList = {ids["targetconfig"]};
        buildPhases = ({ids["sources"]},{ids["frameworks"]},{ids["resources"]},{ids["payload"]},); buildRules = (); dependencies = ();''')
    add("project", f'''isa = PBXProject; buildConfigurationList = {ids["projectconfig"]};
        compatibilityVersion = "Xcode 14.0"; developmentRegion = vi; knownRegions = (vi,en,Base,);
        mainGroup = {ids["group"]}; productRefGroup = {ids["products"]}; projectDirPath = "";
        projectRoot = ""; targets = ({ids["target"]},);''')
    project = ROOT / "IpavitVang.xcodeproj"
    project.mkdir(exist_ok=True)
    (project / "project.pbxproj").write_text('// !$*UTF8*$!\n{archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n' + '\n'.join(objects) + f'\n}}; rootObject = {ids["project"]};}}\n', encoding="utf-8")
    schemes = project / "xcshareddata/xcschemes"
    schemes.mkdir(parents=True, exist_ok=True)
    reference = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ids["target"]}" BuildableName="ipavitvang.app" BlueprintName="ipavitvang" ReferencedContainer="container:IpavitVang.xcodeproj"/>'
    (schemes / "ipavitvang.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.3">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{reference}</BuildActionEntry></BuildActionEntries></BuildAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{reference}</BuildableProductRunnable></LaunchAction>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''', encoding="utf-8")
    manifest = json.loads((ROOT / "SOURCE_MANIFEST.json").read_text(encoding="utf-8"))
    info = {
        "CFBundleDevelopmentRegion": "vi", "CFBundleDisplayName": "ipavitvang",
        "CFBundleExecutable": "$(EXECUTABLE_NAME)", "CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)",
        "CFBundleInfoDictionaryVersion": "6.0", "CFBundleName": "ipavitvang", "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": "1.1.0", "CFBundleVersion": "2", "LSRequiresIPhoneOS": True,
        "UIApplicationSceneManifest": {"UIApplicationSupportsMultipleScenes": False}, "UILaunchScreen": {},
        "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait"],
        "UISupportedInterfaceOrientations~ipad": ["UIInterfaceOrientationPortrait", "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"],
        "UIFileSharingEnabled": False, "LSSupportsOpeningDocumentsInPlace": True,
        "VitvangProjectSHA256": manifest["bundled_project_sha256"]
    }
    (ROOT / "ThreeOneOSFive/Info.plist").write_bytes(plistlib.dumps(info, sort_keys=False))
    print(f"Generated IpavitVang.xcodeproj with {len(sources)} Swift files and one R8 resource")


if __name__ == "__main__":
    main()
