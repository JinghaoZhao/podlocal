#!/usr/bin/env python3
"""Deterministic native Xcode project generator for PodLocal iOS (zero external deps).

Generates `apps/ios/PodLocal.xcodeproj/project.pbxproj` and shared schemes for:
  - `PodLocal` (`madvincent.ai.podlocal`)
  - `PodLocalShareExtension` (`madvincent.ai.podlocal.shareextension`)
"""
from __future__ import annotations

import hashlib
from pathlib import Path

IOS_ROOT = Path(__file__).resolve().parent.parent
PROJ_DIR = IOS_ROOT / "PodLocal.xcodeproj"
SCHEMES_DIR = PROJ_DIR / "xcshareddata" / "xcschemes"

TEAM_ID = "P7WLRKTBY3"
DEPLOYMENT_TARGET = "17.0"
MACOS_DEPLOYMENT_TARGET = "15.0"
MARKETING_VERSION = "1.6"
BUILD_NUMBER = "10"


def uid(seed: str) -> str:
    return hashlib.sha1(seed.encode("utf-8")).hexdigest()[:24].upper()


def rel_files(subdir: str, suffixes: tuple[str, ...]) -> list[str]:
    base = IOS_ROOT / subdir
    found: list[str] = []
    for p in sorted(base.rglob("*")):
        if p.is_file() and p.suffix.lower() in suffixes:
            found.append(p.relative_to(IOS_ROOT).as_posix())
    return found


def file_type_for(path: str) -> str:
    p = path.lower()
    if p.endswith(".swift"):
        return "sourcecode.swift"
    if p.endswith(".xcassets"):
        return "folder.assetcatalog"
    if p.endswith(".plist"):
        return "text.plist.xml"
    if p.endswith(".entitlements"):
        return "text.plist.entitlements"
    if p.endswith(".json"):
        return "text.json"
    if p.endswith(".wav"):
        return "audio.wav"
    return "file"


def generate() -> None:
    shared_swift = rel_files("PodLocalShared", (".swift",))
    app_swift = rel_files("PodLocal", (".swift",))
    ext_swift = rel_files("PodLocalShareExtension", (".swift",))
    demo_resources = rel_files("PodLocal/Resources/DemoData", (".json", ".wav"))

    config_files = [
        "Configuration/PodLocal-Info.plist",
        "ExportOptions-TestFlight.plist",
        "PodLocal/PodLocal.entitlements",
        "PodLocal/PodLocalRelease.entitlements",
        "PodLocalShareExtension/Info.plist",
        "PodLocalShareExtension/PodLocalShareExtension.entitlements",
        "PodLocalShareExtension/PodLocalShareExtensionRelease.entitlements",
    ]
    assets_path = "PodLocal/Assets.xcassets"

    all_file_refs: list[str] = sorted(
        set(shared_swift + app_swift + ext_swift + demo_resources + config_files + [assets_path])
    )

    # Fixed IDs
    proj_id = uid("PROJECT_PODLOCAL")
    main_group_id = uid("GROUP_MAIN")
    products_group_id = uid("GROUP_PRODUCTS")

    app_product_id = uid("PRODUCT_APP")
    ext_product_id = uid("PRODUCT_EXT")

    app_target_id = uid("TARGET_APP")
    ext_target_id = uid("TARGET_EXT")

    app_sources_phase = uid("PHASE_APP_SOURCES")
    app_frameworks_phase = uid("PHASE_APP_FRAMEWORKS")
    app_resources_phase = uid("PHASE_APP_RESOURCES")
    app_embed_ext_phase = uid("PHASE_APP_EMBED_EXT")

    ext_sources_phase = uid("PHASE_EXT_SOURCES")
    ext_frameworks_phase = uid("PHASE_EXT_FRAMEWORKS")
    ext_resources_phase = uid("PHASE_EXT_RESOURCES")

    proj_cfg_list = uid("CFGLIST_PROJ")
    proj_dbg_cfg = uid("CFG_PROJ_DEBUG")
    proj_rel_cfg = uid("CFG_PROJ_RELEASE")

    app_cfg_list = uid("CFGLIST_APP")
    app_dbg_cfg = uid("CFG_APP_DEBUG")
    app_rel_cfg = uid("CFG_APP_RELEASE")

    ext_cfg_list = uid("CFGLIST_EXT")
    ext_dbg_cfg = uid("CFG_EXT_DEBUG")
    ext_rel_cfg = uid("CFG_EXT_RELEASE")

    ext_container_proxy = uid("PROXY_EXT_DEP")
    ext_target_dep = uid("DEP_EXT")
    embed_ext_build_file = uid("BUILDFILE_EMBED_EXT")
    appintents_fr_id = uid("FR_SDK_APPINTENTS_FRAMEWORK")
    appintents_bf_id = uid("BF_APP_FW_APPINTENTS")

    # BuildFile entries
    build_file_lines: list[str] = []
    app_source_bf_ids: list[str] = []
    app_resource_bf_ids: list[str] = []
    ext_source_bf_ids: list[str] = []

    for path in sorted(shared_swift + app_swift):
        bf_id = uid(f"BF_APP_SRC_{path}")
        fr_id = uid(f"FR_{path}")
        app_source_bf_ids.append(bf_id)
        build_file_lines.append(f"\t\t{bf_id} /* {Path(path).name} in Sources */ = {{isa = PBXBuildFile; fileRef = {fr_id} /* {path} */; }};")

    for path in [assets_path] + demo_resources:
        bf_id = uid(f"BF_APP_RES_{path}")
        fr_id = uid(f"FR_{path}")
        app_resource_bf_ids.append(bf_id)
        build_file_lines.append(f"\t\t{bf_id} /* {Path(path).name} in Resources */ = {{isa = PBXBuildFile; fileRef = {fr_id} /* {path} */; }};")

    for path in sorted(shared_swift + ext_swift):
        bf_id = uid(f"BF_EXT_SRC_{path}")
        fr_id = uid(f"FR_{path}")
        ext_source_bf_ids.append(bf_id)
        build_file_lines.append(f"\t\t{bf_id} /* {Path(path).name} in Sources */ = {{isa = PBXBuildFile; fileRef = {fr_id} /* {path} */; }};")

    build_file_lines.append(
        f"\t\t{embed_ext_build_file} /* PodLocalShareExtension.appex in Embed Foundation Extensions */ = "
        f"{{isa = PBXBuildFile; fileRef = {ext_product_id} /* PodLocalShareExtension.appex */; platformFilter = ios; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};"
    )
    build_file_lines.append(
        f"\t\t{appintents_bf_id} /* AppIntents.framework in Frameworks */ = "
        f"{{isa = PBXBuildFile; fileRef = {appintents_fr_id} /* AppIntents.framework */; }};"
    )

    # FileRef entries
    file_ref_lines: list[str] = [
        f'\t\t{app_product_id} /* PodLocal.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = PodLocal.app; sourceTree = BUILT_PRODUCTS_DIR; }};',
        f'\t\t{ext_product_id} /* PodLocalShareExtension.appex */ = {{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = PodLocalShareExtension.appex; sourceTree = BUILT_PRODUCTS_DIR; }};',
        f'\t\t{appintents_fr_id} /* AppIntents.framework */ = {{isa = PBXFileReference; lastKnownFileType = wrapper.framework; name = AppIntents.framework; path = System/Library/Frameworks/AppIntents.framework; sourceTree = SDKROOT; }};',
    ]
    for path in all_file_refs:
        fr_id = uid(f"FR_{path}")
        ftype = file_type_for(path)
        file_ref_lines.append(
            f'\t\t{fr_id} /* {path} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype}; name = "{Path(path).name}"; path = "{path}"; sourceTree = "<group>"; }};'
        )

    # Organize clean top-level groups
    groups = {
        "Configuration": [p for p in all_file_refs if p.startswith("Configuration/") or p == "ExportOptions-TestFlight.plist"],
        "PodLocalShared": [p for p in all_file_refs if p.startswith("PodLocalShared/")],
        "PodLocal": [p for p in all_file_refs if p.startswith("PodLocal/")],
        "PodLocalShareExtension": [p for p in all_file_refs if p.startswith("PodLocalShareExtension/")],
    }

    group_lines: list[str] = []
    top_group_ids: list[str] = []
    for gname, paths in groups.items():
        gid = uid(f"GROUP_{gname}")
        top_group_ids.append(gid)
        children = "\n".join(f"\t\t\t\t{uid(f'FR_{p}')} /* {p} */," for p in paths)
        group_lines.append(
            f"\t\t{gid} /* {gname} */ = {{\n"
            f"\t\t\tisa = PBXGroup;\n"
            f"\t\t\tchildren = (\n"
            f"{children}\n"
            f"\t\t\t);\n"
            f"\t\t\tname = {gname};\n"
            f'\t\t\tsourceTree = "<group>";\n'
            f"\t\t}};"
        )

    main_children = "\n".join(
        [f"\t\t\t\t{gid}," for gid in top_group_ids]
        + [f"\t\t\t\t{products_group_id} /* Products */,"]
    )
    group_lines.insert(
        0,
        f"\t\t{main_group_id} = {{\n"
        f"\t\t\tisa = PBXGroup;\n"
        f"\t\t\tchildren = (\n"
        f"{main_children}\n"
        f"\t\t\t);\n"
        f'\t\t\tsourceTree = "<group>";\n'
        f"\t\t}};",
    )
    group_lines.append(
        f"\t\t{products_group_id} /* Products */ = {{\n"
        f"\t\t\tisa = PBXGroup;\n"
        f"\t\t\tchildren = (\n"
        f"\t\t\t\t{app_product_id} /* PodLocal.app */,\n"
        f"\t\t\t\t{ext_product_id} /* PodLocalShareExtension.appex */,\n"
        f"\t\t\t);\n"
        f"\t\t\tname = Products;\n"
        f'\t\t\tsourceTree = "<group>";\n'
        f"\t\t}};"
    )

    def fmt_list(ids: list[str]) -> str:
        return "\n".join(f"\t\t\t\t{i}," for i in ids)

    pbxproj = f"""// !$*UTF8*$!
{{
	archiveVersion = 1;
	classes = {{
	}};
	objectVersion = 56;
	objects = {{

/* Begin PBXBuildFile section */
{chr(10).join(build_file_lines)}
/* End PBXBuildFile section */

/* Begin PBXContainerItemProxy section */
		{ext_container_proxy} /* PBXContainerItemProxy */ = {{
			isa = PBXContainerItemProxy;
			containerPortal = {proj_id} /* Project object */;
			proxyType = 1;
			remoteGlobalIDString = {ext_target_id};
			remoteInfo = PodLocalShareExtension;
		}};
/* End PBXContainerItemProxy section */

/* Begin PBXCopyFilesBuildPhase section */
		{app_embed_ext_phase} /* Embed Foundation Extensions */ = {{
			isa = PBXCopyFilesBuildPhase;
			buildActionMask = 2147483647;
			dstPath = "";
			dstSubfolderSpec = 13;
			files = (
				{embed_ext_build_file} /* PodLocalShareExtension.appex in Embed Foundation Extensions */,
			);
			name = "Embed Foundation Extensions";
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXCopyFilesBuildPhase section */

/* Begin PBXFileReference section */
{chr(10).join(file_ref_lines)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
		{app_frameworks_phase} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{appintents_bf_id} /* AppIntents.framework in Frameworks */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{ext_frameworks_phase} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
{chr(10).join(group_lines)}
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		{app_target_id} /* PodLocal */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {app_cfg_list} /* Build configuration list for PBXNativeTarget "PodLocal" */;
			buildPhases = (
				{app_sources_phase} /* Sources */,
				{app_frameworks_phase} /* Frameworks */,
				{app_resources_phase} /* Resources */,
				{app_embed_ext_phase} /* Embed Foundation Extensions */,
			);
			buildRules = (
			);
			dependencies = (
				{ext_target_dep} /* PBXTargetDependency */,
			);
			name = PodLocal;
			productName = PodLocal;
			productReference = {app_product_id} /* PodLocal.app */;
			productType = "com.apple.product-type.application";
		}};
		{ext_target_id} /* PodLocalShareExtension */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {ext_cfg_list} /* Build configuration list for PBXNativeTarget "PodLocalShareExtension" */;
			buildPhases = (
				{ext_sources_phase} /* Sources */,
				{ext_frameworks_phase} /* Frameworks */,
				{ext_resources_phase} /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = PodLocalShareExtension;
			productName = PodLocalShareExtension;
			productReference = {ext_product_id} /* PodLocalShareExtension.appex */;
			productType = "com.apple.product-type.app-extension";
		}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		{proj_id} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 1600;
				LastUpgradeCheck = 1600;
				TargetAttributes = {{
					{app_target_id} = {{
						CreatedOnToolsVersion = 16.0;
						DevelopmentTeam = {TEAM_ID};
						ProvisioningStyle = Automatic;
					}};
					{ext_target_id} = {{
						CreatedOnToolsVersion = 16.0;
						DevelopmentTeam = {TEAM_ID};
						ProvisioningStyle = Automatic;
					}};
				}};
			}};
			buildConfigurationList = {proj_cfg_list} /* Build configuration list for PBXProject "PodLocal" */;
			compatibilityVersion = "Xcode 14.0";
			developmentRegion = en;
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
				Base,
			);
			mainGroup = {main_group_id};
			productRefGroup = {products_group_id} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{app_target_id} /* PodLocal */,
				{ext_target_id} /* PodLocalShareExtension */,
			);
		}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
		{app_resources_phase} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{fmt_list(app_resource_bf_ids)}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{ext_resources_phase} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		{app_sources_phase} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{fmt_list(app_source_bf_ids)}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{ext_sources_phase} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{fmt_list(ext_source_bf_ids)}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXSourcesBuildPhase section */

/* Begin PBXTargetDependency section */
		{ext_target_dep} /* PBXTargetDependency */ = {{
			isa = PBXTargetDependency;
			platformFilter = ios;
			target = {ext_target_id} /* PodLocalShareExtension */;
			targetProxy = {ext_container_proxy} /* PBXContainerItemProxy */;
		}};
/* End PBXTargetDependency section */

/* Begin XCBuildConfiguration section */
		{proj_dbg_cfg} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS = YES;
				CLANG_ENABLE_MODULES = YES;
				CLANG_ENABLE_OBJC_ARC = YES;
				CODE_SIGN_STYLE = Automatic;
				CURRENT_PROJECT_VERSION = {BUILD_NUMBER};
				DEBUG_INFORMATION_FORMAT = dwarf;
				DEVELOPMENT_TEAM = {TEAM_ID};
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				ENABLE_TESTABILITY = YES;
				GCC_OPTIMIZATION_LEVEL = 0;
				IPHONEOS_DEPLOYMENT_TARGET = {DEPLOYMENT_TARGET};
				MARKETING_VERSION = {MARKETING_VERSION};
				MTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;
				ONLY_ACTIVE_ARCH = YES;
				SDKROOT = iphoneos;
				SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";
				SWIFT_OPTIMIZATION_LEVEL = "-Onone";
				SWIFT_VERSION = 5.0;
			}};
			name = Debug;
		}};
		{proj_rel_cfg} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS = YES;
				CLANG_ENABLE_MODULES = YES;
				CLANG_ENABLE_OBJC_ARC = YES;
				CODE_SIGN_STYLE = Automatic;
				CURRENT_PROJECT_VERSION = {BUILD_NUMBER};
				DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
				DEVELOPMENT_TEAM = {TEAM_ID};
				ENABLE_NS_ASSERTIONS = NO;
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				IPHONEOS_DEPLOYMENT_TARGET = {DEPLOYMENT_TARGET};
				MARKETING_VERSION = {MARKETING_VERSION};
				SDKROOT = iphoneos;
				SWIFT_COMPILATION_MODE = wholemodule;
				SWIFT_VERSION = 5.0;
				VALIDATE_PRODUCT = YES;
			}};
			name = Release;
		}};
		{app_dbg_cfg} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
				ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
				CODE_SIGN_ENTITLEMENTS = PodLocal/PodLocal.entitlements;
				"CODE_SIGN_ENTITLEMENTS[sdk=macosx*]" = PodLocal/PodLocalMac.entitlements;
				CODE_SIGN_IDENTITY = "Apple Development";
				CODE_SIGN_STYLE = Automatic;
				DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER = NO;
				DEVELOPMENT_TEAM = {TEAM_ID};
				ENABLE_HARDENED_RUNTIME = YES;
				ENABLE_PREVIEWS = YES;
				GENERATE_INFOPLIST_FILE = YES;
				INFOPLIST_FILE = "Configuration/PodLocal-Info.plist";
				INFOPLIST_KEY_CFBundleDisplayName = PodLocal;
				INFOPLIST_KEY_LSApplicationCategoryType = "public.app-category.productivity";
				INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES;
				INFOPLIST_KEY_UILaunchScreen_Generation = YES;
				INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";
				INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone = "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";
				IPHONEOS_DEPLOYMENT_TARGET = {DEPLOYMENT_TARGET};
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				MACOSX_DEPLOYMENT_TARGET = {MACOS_DEPLOYMENT_TARGET};
				PRODUCT_BUNDLE_IDENTIFIER = madvincent.ai.podlocal;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SUPPORTED_PLATFORMS = "iphoneos iphonesimulator macosx";
				SUPPORTS_MACCATALYST = YES;
				SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = NO;
				SWIFT_EMIT_LOC_STRINGS = YES;
				TARGETED_DEVICE_FAMILY = "1,2";
			}};
			name = Debug;
		}};
		{app_rel_cfg} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
				ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
				CODE_SIGN_ENTITLEMENTS = PodLocal/PodLocalRelease.entitlements;
				"CODE_SIGN_ENTITLEMENTS[sdk=macosx*]" = PodLocal/PodLocalMac.entitlements;
				CODE_SIGN_IDENTITY = "Apple Development";
				CODE_SIGN_STYLE = Automatic;
				DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER = NO;
				DEVELOPMENT_TEAM = {TEAM_ID};
				ENABLE_HARDENED_RUNTIME = YES;
				ENABLE_PREVIEWS = NO;
				GENERATE_INFOPLIST_FILE = YES;
				INFOPLIST_FILE = "Configuration/PodLocal-Info.plist";
				INFOPLIST_KEY_CFBundleDisplayName = PodLocal;
				INFOPLIST_KEY_LSApplicationCategoryType = "public.app-category.productivity";
				INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES;
				INFOPLIST_KEY_UILaunchScreen_Generation = YES;
				INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";
				INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone = "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";
				IPHONEOS_DEPLOYMENT_TARGET = {DEPLOYMENT_TARGET};
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				MACOSX_DEPLOYMENT_TARGET = {MACOS_DEPLOYMENT_TARGET};
				PRODUCT_BUNDLE_IDENTIFIER = madvincent.ai.podlocal;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SUPPORTED_PLATFORMS = "iphoneos iphonesimulator macosx";
				SUPPORTS_MACCATALYST = YES;
				SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = NO;
				SWIFT_EMIT_LOC_STRINGS = YES;
				TARGETED_DEVICE_FAMILY = "1,2";
			}};
			name = Release;
		}};
		{ext_dbg_cfg} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				APPLICATION_EXTENSION_API_ONLY = YES;
				CODE_SIGN_ENTITLEMENTS = PodLocalShareExtension/PodLocalShareExtension.entitlements;
				CODE_SIGN_IDENTITY = "Apple Development";
				CODE_SIGN_STYLE = Automatic;
				DEVELOPMENT_TEAM = {TEAM_ID};
				GENERATE_INFOPLIST_FILE = YES;
				INFOPLIST_FILE = PodLocalShareExtension/Info.plist;
				INFOPLIST_KEY_CFBundleDisplayName = "Send to PodLocal";
				IPHONEOS_DEPLOYMENT_TARGET = {DEPLOYMENT_TARGET};
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
					"@executable_path/../../Frameworks",
				);
				PRODUCT_BUNDLE_IDENTIFIER = madvincent.ai.podlocal.shareextension;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SKIP_INSTALL = YES;
				SUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
				TARGETED_DEVICE_FAMILY = "1,2";
			}};
			name = Debug;
		}};
		{ext_rel_cfg} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				APPLICATION_EXTENSION_API_ONLY = YES;
				CODE_SIGN_ENTITLEMENTS = PodLocalShareExtension/PodLocalShareExtensionRelease.entitlements;
				CODE_SIGN_IDENTITY = "Apple Development";
				CODE_SIGN_STYLE = Automatic;
				DEVELOPMENT_TEAM = {TEAM_ID};
				GENERATE_INFOPLIST_FILE = YES;
				INFOPLIST_FILE = PodLocalShareExtension/Info.plist;
				INFOPLIST_KEY_CFBundleDisplayName = "Send to PodLocal";
				IPHONEOS_DEPLOYMENT_TARGET = {DEPLOYMENT_TARGET};
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
					"@executable_path/../../Frameworks",
				);
				PRODUCT_BUNDLE_IDENTIFIER = madvincent.ai.podlocal.shareextension;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SKIP_INSTALL = YES;
				SUPPORTED_PLATFORMS = "iphoneos iphonesimulator";
				TARGETED_DEVICE_FAMILY = "1,2";
			}};
			name = Release;
		}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		{proj_cfg_list} /* Build configuration list for PBXProject "PodLocal" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{proj_dbg_cfg} /* Debug */,
				{proj_rel_cfg} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{app_cfg_list} /* Build configuration list for PBXNativeTarget "PodLocal" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{app_dbg_cfg} /* Debug */,
				{app_rel_cfg} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{ext_cfg_list} /* Build configuration list for PBXNativeTarget "PodLocalShareExtension" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{ext_dbg_cfg} /* Debug */,
				{ext_rel_cfg} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
/* End XCConfigurationList section */
	}};
	rootObject = {proj_id} /* Project object */;
}}
"""

    PROJ_DIR.mkdir(parents=True, exist_ok=True)
    SCHEMES_DIR.mkdir(parents=True, exist_ok=True)
    (PROJ_DIR / "project.pbxproj").write_text(pbxproj, encoding="utf-8")

    app_scheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{app_target_id}"
               BuildableName = "PodLocal.app"
               BlueprintName = "PodLocal"
               ReferencedContainer = "container:PodLocal.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "PodLocal.app"
            BlueprintName = "PodLocal"
            ReferencedContainer = "container:PodLocal.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "PodLocal.app"
            BlueprintName = "PodLocal"
            ReferencedContainer = "container:PodLocal.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""
    (SCHEMES_DIR / "PodLocal.xcscheme").write_text(app_scheme, encoding="utf-8")

    ext_scheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   wasCreatedForAppExtension = "YES"
   version = "2.0">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{ext_target_id}"
               BuildableName = "PodLocalShareExtension.appex"
               BlueprintName = "PodLocalShareExtension"
               ReferencedContainer = "container:PodLocal.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{app_target_id}"
               BuildableName = "PodLocal.app"
               BlueprintName = "PodLocal"
               ReferencedContainer = "container:PodLocal.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = ""
      selectedLauncherIdentifier = "Xcode.IDEFoundation.Launcher.PosixSpawn"
      launchStyle = "0"
      askForAppToLaunch = "Yes"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      launchAutomaticallySubstyle = "2">
   </LaunchAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""
    (SCHEMES_DIR / "PodLocalShareExtension.xcscheme").write_text(ext_scheme, encoding="utf-8")
    print(f"Generated {PROJ_DIR / 'project.pbxproj'} ({len(app_source_bf_ids)} app sources, {len(ext_source_bf_ids)} ext sources, {len(app_resource_bf_ids)} resources)")


if __name__ == "__main__":
    generate()
