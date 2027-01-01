# Copyright 2024 DreamWorks Animation LLC
# SPDX-License-Identifier: Apache-2.0

# ================================================
# Convenience variables for checking the platform
# ================================================

set(UnixPlatforms Linux Darwin)
if(CMAKE_SYSTEM_NAME IN_LIST UnixPlatforms)
    set(IsUnixPlatform TRUE)
endif()

set(LinuxPlatforms Linux)
if(CMAKE_SYSTEM_NAME IN_LIST LinuxPlatforms)
    set(IsLinuxPlatform TRUE)
endif()

set(DarwinPlatforms Darwin)
if(CMAKE_SYSTEM_NAME IN_LIST DarwinPlatforms)
    set(IsDarwinPlatform TRUE)
endif()

set(WindowsPlatforms Windows)
if(CMAKE_SYSTEM_NAME IN_LIST WindowsPlatforms)
    set(IsWindowsPlatform TRUE)
endif()

# ================================================
# Platform-specific globals
# ================================================
include(CheckLanguage)

# Starts ISPC_HEADER_DIRECTORY, which is relative to the build directory. On Windows a leading slash
# would mean the root of the drive.
set(GLOBAL_ISPC_HEADER_ROOT "/")

if(IsUnixPlatform)
    list(APPEND GLOBAL_COMPILE_DEFINITIONS PLATFORM_UNIX)
endif()

if(IsLinuxPlatform)
    list(APPEND GLOBAL_COMPILE_DEFINITIONS PLATFORM_LINUX)
endif()

if(IsDarwinPlatform)
    list(APPEND GLOBAL_COMPILE_DEFINITIONS PLATFORM_APPLE)
endif()

if(IsWindowsPlatform)
    list(APPEND GLOBAL_COMPILE_DEFINITIONS PLATFORM_WINDOWS)
endif()

if(IsDarwinPlatform)
    check_language(OBJCXX)

    if(CMAKE_OBJCXX_COMPILER)
        enable_language(OBJCXX)
    endif()

    if (CMAKE_CXX_COMPILER_ID STREQUAL Clang)
        set(CMAKE_CXX_STANDARD 17)
    endif()

    # Ignore Homebrew packages
    set(CMAKE_IGNORE_PATH /opt/homebrew)
    set(CMAKE_IGNORE_PREFIX_PATH /opt/homebrew)

    set(ISPC_COMPILER $ENV{ISPC} CACHE STRING "Path to ISPC compiler")
    set(CMAKE_XCODE_ATTRIBUTE_OTHER_CODE_SIGN_FLAGS "-o linker-signed")
    set(GLOBAL_LINK_FLAGS "-Wl,-ld_classic")
    set(GLOBAL_INSTALL_RPATH "@loader_path/" "@loader_path/../lib")
    set(GLOBAL_ISPC_FLAGS -D__aarch64__ -D__APPLE__ -D__ARM_NEON__)
    set(GLOBAL_ISPC_INSTRUCTION_SETS neon-i32x4)
    set(CMAKE_OSX_ARCHITECTURES arm64)

    # scene_rdl2's Platform.h defines __SSE3__/__SSE4_2__ etc on aarch64 to
    # drive sse2neon emulation, which makes OIIO's headers include x86 intrinsics headers.
    # Manually disable these headers here, instead of having to add this in every file that includes OIIO.
    list(APPEND GLOBAL_COMPILE_DEFINITIONS
        __IMMINTRIN_H=
        __NMMINTRIN_H=
        OIIO_NO_SSE=1
        OIIO_NO_AVX=1
        OIIO_NO_AVX2=1
    )

elseif(IsWindowsPlatform)
    set(GLOBAL_ISPC_HEADER_ROOT "${CMAKE_BINARY_DIR}/")
    # Tells the headers shared with C++ to use the layout of Microsoft's compiler and standard library
    set(GLOBAL_ISPC_FLAGS -DMSVC_LAYOUT)
    # /arch:AVX2 makes the C++ compiler define __AVX__ and __AVX2__, but not the SSE macros.
    set(GLOBAL_CPP_FLAGS
        $<$<COMPILE_LANGUAGE:ISPC>:__AVX__>
        $<$<COMPILE_LANGUAGE:C,CXX>:__SSE3__>
        $<$<COMPILE_LANGUAGE:C,CXX>:__SSSE3__>
        $<$<COMPILE_LANGUAGE:C,CXX>:__SSE4_1__>
        $<$<COMPILE_LANGUAGE:C,CXX>:__SSE4_2__>
        $<$<COMPILE_LANGUAGE:C,CXX>:__PRETTY_FUNCTION__=__FUNCSIG__>
    )
    list(APPEND GLOBAL_COMPILE_DEFINITIONS
        NOMINMAX
        WIN32_LEAN_AND_MEAN
        _USE_MATH_DEFINES
        _CRT_SECURE_NO_WARNINGS
        BOOST_ALL_NO_LIB
        _HAS_AUTO_PTR_ETC=1 # std::random_shuffle etc, as for libc++
    )
    # Few symbols are marked for export, so export every function. Data has to be marked.
    set(CMAKE_WINDOWS_EXPORT_ALL_SYMBOLS ON)
    set(GLOBAL_ISPC_INSTRUCTION_SETS avx2-i32x8)
    # Some shading functions need more than the default 1 MB of stack (e.g. StochasticFlakes). Use 8 MB, as on Linux.
    # Threads which don't ask for a size get the program's, too.
    add_link_options($<$<STREQUAL:$<TARGET_PROPERTY:TYPE>,EXECUTABLE>:/STACK:8388608>)
    # Programs use UTF-8 as their code page, for file names with characters outside ASCII.
    add_link_options(
        "$<$<STREQUAL:$<TARGET_PROPERTY:TYPE>,EXECUTABLE>:/MANIFEST:EMBED>"
        "$<$<STREQUAL:$<TARGET_PROPERTY:TYPE>,EXECUTABLE>:/MANIFESTINPUT:${CMAKE_CURRENT_LIST_DIR}/OMR_Windows.manifest>")

else() # Linux
    set(GLOBAL_CPP_FLAGS __AVX__)
    set(GLOBAL_LINK_FLAGS "-Wl,--enable-new-dtags")
    set(GLOBAL_INSTALL_RPATH "$ORIGIN" "$ORIGIN/../lib64" "${COMPILER_LIBRARY_DIR}")
    set(GLOBAL_ISPC_INSTRUCTION_SETS avx2-i32x8)
endif()

# ================================================
# Lets a project include its own headers as <package/...>, from the build directory (generated headers) and from the
# source directory. Elsewhere, Git makes the link in the source directory.
# ================================================
function(omr_include_links package)
    if(NOT IsWindowsPlatform)
        file(CREATE_LINK ../lib ${PROJECT_BINARY_DIR}/include/${package} SYMBOLIC)
        return()
    endif()

    # Symbolic links need extra rights on Windows, but directory junctions don't. Git checks out the
    # include/${package} link as a text file, so that gets a junction too.
    foreach(pair "include|${PROJECT_BINARY_DIR}/lib" "source_include|${PROJECT_SOURCE_DIR}/lib")
        string(REPLACE "|" ";" pair "${pair}")
        list(GET pair 0 directory)
        list(GET pair 1 target)
        set(link "${PROJECT_BINARY_DIR}/${directory}/${package}")
        if(NOT EXISTS "${link}")
            file(MAKE_DIRECTORY "${PROJECT_BINARY_DIR}/${directory}" "${target}")
            file(TO_NATIVE_PATH "${link}" link)
            file(TO_NATIVE_PATH "${target}" target)
            execute_process(COMMAND cmd /c mklink /J "${link}" "${target}" OUTPUT_QUIET COMMAND_ERROR_IS_FATAL ANY)
        endif()
    endforeach()
    include_directories("${PROJECT_BINARY_DIR}/source_include")
endfunction()

# ================================================
# Options
# ================================================
if(IsLinuxPlatform)
    option(MOONRAY_USE_OPTIX "Whether to enable XPU mode and Optix denoising" YES)
elseif(IsDarwinPlatform)
    option(MOONRAY_USE_METAL "Whether to enable XPU mode and OIDN Metal denoising" YES)
endif()

if(CMAKE_CXX_COMPILER_LOADED)
    include(OMR_Atomic)
endif()

# For a library that calls functions of a library which itself links to it. Windows needs to know where every function
# comes from when it links, so this makes an import library from <name>.def in the current folder, which lists those
# functions, and links the target to it. The other platforms find the functions when the program runs.
function(omr_windows_imports target name)
    if(NOT IsWindowsPlatform)
        return()
    endif()
    set(importLibrary ${CMAKE_CURRENT_BINARY_DIR}/${name}.lib)
    if(NOT TARGET ${name})
        add_custom_command(OUTPUT ${importLibrary}
            COMMAND ${CMAKE_AR} /nologo /machine:x64 /def:${CMAKE_CURRENT_SOURCE_DIR}/${name}.def /out:${importLibrary}
            DEPENDS ${CMAKE_CURRENT_SOURCE_DIR}/${name}.def
            VERBATIM)
        add_custom_target(${name} DEPENDS ${importLibrary})
    endif()
    target_link_libraries(${target} PRIVATE ${importLibrary})
    add_dependencies(${target} ${name})
endfunction()
