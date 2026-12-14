{
  pkgs,
  system,
  lib,
  ...
}: {
  boot.extraModprobeConfig = ''
    options nvidia NVreg_RestrictProfilingToAdminUsers=0
  '';

  environment.systemPackages = with pkgs;
    [
      btop-cuda # nvitop
      nvidia_oc # gwe
      nvtopPackages.nvidia
      nvidia-vaapi-driver
      adaptivecppWithCuda
    ]
    ++ (with cudaPackages; [
      cudatoolkit
      cuda_cudart
      cuda_cccl
      cuda_opencl
      cuda_nvcc
      cuda_gdb

      # libnvjitlink
      # cuda_sandbox_dev
      cudnn
      # cudnn-frontend

      saxpy

      cuda_sanitizer_api
      cuda_profiler_api
      # cuda_nvrtc
      # cuda_cupti
      nsight_compute
      nsight_systems
      # cuda_nvvp
      # cuda_nvprune
      # cuda_nvprof

      libcusparse
      libcusparse_lt
      libcublas
      libcurand
      libcusolver
      libcutensor

      libcufile
      # cuda_nvdisasm
      # cuda_cuobjdump
    ]);
}
