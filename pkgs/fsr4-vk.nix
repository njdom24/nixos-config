{
  lib,
  stdenv,
  src,
  fetchzip,
  cmake,
  python3,
  git,
  llvm,
  vulkan-loader,
}:

let
  # The FSR 4.1.1 models and shaders are extracted from AMD's DX12 DLL at build
  # time. fsr4-vk pins its SHA-256 (tools/extract/sdk.py) and checks it itself
  sdk = fetchzip {
    url = "https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/releases/download/v2.3.0/FidelityFX-Samples-v2.3.0-prebuilt.zip";
    stripRoot = false;
    # Keep only the DLL out of the 127 MB archive
    postFetch = ''
      dll=Samples/Upscalers/FidelityFX_FSR/dx12/x64/Release/amd_fidelityfx_upscaler_dx12.dll
      mv "$out/$dll" "$TMPDIR/"
      rm -rf "$out"/*
      mv "$TMPDIR/amd_fidelityfx_upscaler_dx12.dll" "$out/"
    '';
    hash = "sha256-byoHpnQFjW/S+MQKzF1nDou94b9PTLlDNQ/NrBnOOCo=";
  };
in
stdenv.mkDerivation {
  pname = "fsr4-vk";
  version = "4.1.1-unstable-${src.lastModifiedDate or "unknown"}";

  inherit src;

  nativeBuildInputs = [
    cmake
    python3 # 3.14+, has zstd built in
    git # git apply for the bundled dxil-spirv patch
    llvm # llvm-objdump
  ];

  buildInputs = [ vulkan-loader ];

  # Builds the pinned dxil-spirv, SPIRV-Tools and glslang from the submodules,
  # then extracts, translates and patches the assets into ./assets
  preConfigure = ''
    patchShebangs tools
    python3 tools/setup.py --dll ${sdk}/amd_fidelityfx_upscaler_dx12.dll
    cmakeFlagsArray+=("-DFSR4_ASSET_ROOT=$PWD/assets")
  '';

  cmakeFlags = [
    (lib.cmakeBool "FSR4_EMBEDDED_ASSETS" true)
  ];

  installPhase = ''
    runHook preInstall
    install -Dm755 amd_fidelityfx_upscaler_vk.so -t $out/lib
    runHook postInstall
  '';

  meta = {
    description = "Vulkan implementation of FSR 4.1.1 (FP8 and INT8) using AMD's models";
    homepage = "https://github.com/Astyyyyy/fsr4-vk";
    license = lib.licenses.gpl3Only;
    platforms = [ "x86_64-linux" ];
  };
}
