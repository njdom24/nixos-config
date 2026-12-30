{
  lib,
  stdenv,
  src,
  cmake,
  ninja,
  shaderc,
  freetype,
  SDL2,
  vulkan-headers,
  # Provides FSR 4, installed next to the layer as amd_fidelityfx_upscaler_vk.so
  fsr4-vk ? null,
}:

stdenv.mkDerivation {
  pname = "nativescaler";
  version = "0.1.0-unstable-${src.lastModifiedDate or "unknown"}";

  inherit src;

  nativeBuildInputs = [
    cmake
    ninja
    shaderc # glslc
  ];

  buildInputs = [
    freetype
    SDL2 # headers only, the layer hooks the game's own SDL
    vulkan-headers # >= 1.4.335, or CMake tries to download them
  ];

  cmakeFlags = [
    (lib.cmakeBool "NATIVESCALER_TESTS" false)
  ] ++ lib.optional (fsr4-vk != null)
    (lib.cmakeFeature "NATIVESCALER_FFX_PROVIDER" "${fsr4-vk}/lib/amd_fidelityfx_upscaler_vk.so");

  meta = {
    description = "OptiScaler for native Linux games: a Vulkan layer that replaces DLSS with FSR";
    homepage = "https://github.com/optiscaler/NativeScaler";
    license = with lib.licenses; [ gpl3Only mit lgpl21Plus bitstreamVera ];
    platforms = [ "x86_64-linux" ];
  };
}
