# Used only for native codec dependencies, with the same SDK as ohrs.
set(OHOS_ARCH arm64-v8a CACHE STRING "HarmonyOS ABI" FORCE)
include("$ENV{OHOS_NDK_HOME}/native/build/cmake/ohos.toolchain.cmake")
