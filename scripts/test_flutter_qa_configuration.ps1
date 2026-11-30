#Requires -Version 7.0
$ErrorActionPreference='Stop'
$root=Join-Path ([IO.Path]::GetTempPath()) ('vedasentio-cmake-'+[Guid]::NewGuid().ToString('N'))
$script=(Resolve-Path "$PSScriptRoot/../mobile/windows/qa_no_firebase.cmake").Path.Replace('\','/')
try {
    New-Item -ItemType Directory -Path $root|Out-Null
    $check=Join-Path $root 'check.cmake'
@'
file(MAKE_DIRECTORY "${FLUTTER_MANAGED_DIR}/ephemeral")
file(WRITE "${FLUTTER_MANAGED_DIR}/ephemeral/generated_config.cmake" "set(ENV_LINE \"DART_DEFINES=${QA_DEFINE}\")\n")
file(WRITE "${FLUTTER_MANAGED_DIR}/generated_plugins.cmake" "list(APPEND FLUTTER_PLUGIN_LIST\n  firebase_core\n  flutter_secure_storage_windows\n  integration_test\n)\n")
file(WRITE "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc" "#include <firebase_core/firebase_core_plugin_c_api.h>\n#include <integration_test/integration_test_plugin.h>\nvoid RegisterPlugins() {\n  FirebaseCorePluginCApiRegisterWithRegistrar(\n      registry->GetRegistrarForPlugin(\"FirebaseCorePluginCApi\"));\n  KeepOtherPlugins();\n}\n")
file(SHA256 "${FLUTTER_MANAGED_DIR}/generated_plugins.cmake" before_rules)
file(SHA256 "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc" before_registrant)
include("${QA_SCRIPT}")
file(SHA256 "${FLUTTER_MANAGED_DIR}/generated_plugins.cmake" after_rules)
file(SHA256 "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc" after_registrant)
if(NOT before_rules STREQUAL after_rules OR NOT before_registrant STREQUAL after_registrant)
  message(FATAL_ERROR "Generated source files were changed")
endif()
if(EXPECT_QA)
  if(NOT CMAKE_CONFIGURATION_TYPES STREQUAL "Debug")
    message(FATAL_ERROR "QA allowed a non-debug configuration")
  endif()
  file(READ "${VEDASENTIO_PLUGIN_RULES}" rules)
  file(READ "${VEDASENTIO_PLUGIN_REGISTRANT}" registrant)
  if(rules MATCHES "firebase_core" OR registrant MATCHES "FirebaseCorePlugin" OR NOT rules MATCHES "integration_test" OR NOT registrant MATCHES "KeepOtherPlugins")
    message(FATAL_ERROR "QA filtering changed unrelated plugins or kept Firebase")
  endif()
else()
  if(NOT VEDASENTIO_PLUGIN_RULES STREQUAL "${FLUTTER_MANAGED_DIR}/generated_plugins.cmake" OR NOT VEDASENTIO_PLUGIN_REGISTRANT STREQUAL "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc")
    message(FATAL_ERROR "Normal configuration no longer uses generated plugins")
  endif()
endif()
'@ | Set-Content -LiteralPath $check
    foreach ($mode in @('unset','false','true')) {
        $case=Join-Path $root $mode
        New-Item -ItemType Directory -Path $case|Out-Null
        $encoded=if ($mode -eq 'unset') {''} else {[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("VEDASENTIO_QA_DISABLE_PUSH=$mode"))}
        $expected=if ($mode -eq 'true') {'ON'} else {'OFF'}
        Push-Location $case
        try {
            cmake "-DQA_SCRIPT=$script" "-DFLUTTER_MANAGED_DIR=$($case.Replace('\','/'))/flutter" "-DQA_DEFINE=$encoded" "-DEXPECT_QA=$expected" -P $check
            if ($LASTEXITCODE) {throw "CMake configuration regression failed: $mode"}
        } finally {Pop-Location}
        Write-Host "[QA CONFIG] PASS $($mode): generated files preserved."
    }
} finally {
    $resolved=[IO.Path]::GetFullPath($root)
    if (-not $resolved.StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()),[StringComparison]::OrdinalIgnoreCase) -or (Split-Path $resolved -Leaf) -cnotmatch '^vedasentio-cmake-[a-f0-9]{32}$') {throw 'Refusing unsafe fixture cleanup.'}
    if (Test-Path -LiteralPath $resolved) {Remove-Item -LiteralPath $resolved -Recurse -Force}
}
exit 0
