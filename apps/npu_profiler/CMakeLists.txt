#
# Copyright (c) 2026, Zacchaeus / Synaptics
#
# NPU Profiler — custom application for the Synaptics SR200 (SR257 RDK).
#
# Loads a TORQ VMFB model (embedded or from microSD), runs repeated
# inferences on the SyNPU, and emits JSON profiling metrics on the
# CM85 console.
#

cmake_minimum_required(VERSION 3.20.0)
find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})

project(npu_profiler CXX C)

# ---------------------------------------------------------------------------
# TORQ runtime (shared with the vendor NPU samples)
# ---------------------------------------------------------------------------
# Locate the synaptics module (NPU sample helpers and models) among the
# Zephyr modules; fall back to the west workspace layout.
set(_SYNA_MODULE "")
foreach(_mod IN LISTS ZEPHYR_MODULES)
  if(_mod MATCHES "/synaptics$")
    set(_SYNA_MODULE "${_mod}")
  endif()
endforeach()
if(NOT _SYNA_MODULE)
  get_filename_component(_TOPDIR "${CMAKE_CURRENT_LIST_DIR}/../.." ABSOLUTE)
  set(_SYNA_MODULE "${_TOPDIR}/synaptics")
endif()
set(_NPU_SAMPLES "${_SYNA_MODULE}/samples/drivers/npu")
set(_MODELS_DIR "${_NPU_SAMPLES}/files/models")

include(${_NPU_SAMPLES}/cmake/prepare_torq_release.cmake)
include(${_NPU_SAMPLES}/cmake/build_torq_runtime.cmake)

if(NOT TARGET torq::engine)
  if(EXISTS "${TORQ_COMPILER_SRC_DIR}/runtime/fw/torq_engine/CMakeLists.txt")
    add_subdirectory("${TORQ_COMPILER_SRC_DIR}/runtime/fw/torq_engine"
                     "${CMAKE_BINARY_DIR}/torq_engine")
  else()
    message(FATAL_ERROR "torq::engine target not found and runtime/fw/torq_engine directory missing")
  endif()
endif()

# ---------------------------------------------------------------------------
# Embedded models (Phase 1: no storage required)
# ---------------------------------------------------------------------------
set(gen_dir ${ZEPHYR_BINARY_DIR}/include/generated)

if(CONFIG_NPU_PROFILER_EMBED_MBV2)
  generate_inc_file_for_target(app
    ${_MODELS_DIR}/mbv2_1x224x224x3_i8/MobileNetV2_int8.vmfb
    ${gen_dir}/model_mbv2.inc)
  target_sources(app PRIVATE ${gen_dir}/model_mbv2.inc)
  message(STATUS "[npu_profiler] embedding mbv2 model (${_MODELS_DIR}/mbv2_1x224x224x3_i8)")
endif()

if(CONFIG_NPU_PROFILER_EMBED_FACE)
  generate_inc_file_for_target(app
    ${_MODELS_DIR}/face_1x320x320x1_i8/face.vmfb
    ${gen_dir}/model_face.inc)
  target_sources(app PRIVATE ${gen_dir}/model_face.inc)
  message(STATUS "[npu_profiler] embedding face model (${_MODELS_DIR}/face_1x320x320x1_i8)")
endif()

if(CONFIG_NPU_PROFILER_EMBED_ADD)
  generate_inc_file_for_target(app
    ${_MODELS_DIR}/add_1x56x56x24_i8/add.vmfb
    ${gen_dir}/model_add.inc)
  target_sources(app PRIVATE ${gen_dir}/model_add.inc)
  message(STATUS "[npu_profiler] embedding add model (${_MODELS_DIR}/add_1x56x56x24_i8)")
endif()

# Reuse the vendor raw-sector storage helper (works on the SD/eMMC controller)
target_sources(app PRIVATE
  main.cpp
  ${_NPU_SAMPLES}/util/emmc_loader.c
)

target_include_directories(app PRIVATE
  ${CMAKE_CURRENT_LIST_DIR}
  ${_NPU_SAMPLES}/util
)

target_link_libraries(app PRIVATE torq::engine)
