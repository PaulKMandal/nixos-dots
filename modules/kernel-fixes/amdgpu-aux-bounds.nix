# Temporary backport only for the kernel against which it was prepared.
# For newer kernels do not apply an unreviewed, version-specific patch.
# Verify that the upstream DMUB AUX bounds fix is present before relying on it.
{ config, lib, ... }:

let
  isBackportKernel = config.boot.kernelPackages.kernel.version == "6.12.90";
  isCurrentKernel = config.boot.kernelPackages.kernel.version == "6.18.59";
in
{
  warnings = lib.optional (!isBackportKernel && !isCurrentKernel)
    "AMDGPU AUX bounds backport inactive for kernel ${config.boot.kernelPackages.kernel.version}; review upstream fix before relying on it.";

  boot.kernelPatches = lib.optionals isBackportKernel [
    {
      name = "amdgpu-dmub-aux-reply-bounds";
      patch = ./amdgpu-dmub-aux-reply-bounds.patch;
    }
  ] ++ lib.optionals isCurrentKernel [
    {
      name = "amdgpu-dmub-aux-reply-bounds-6.18.59";
      patch = ./amdgpu-dmub-aux-reply-bounds-6.18.59.patch;
    }
  ];
}
