cmake_minimum_required(VERSION 3.20)
project(harris_corner_accelerator LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_library(harris_reference src/harris_reference.cpp)
target_include_directories(harris_reference PUBLIC include)
target_compile_options(harris_reference PRIVATE -Wall -Wextra -Wpedantic -Wconversion -Wshadow)

add_library(harris_stream_model src/harris_stream_model.cpp)
target_include_directories(harris_stream_model PUBLIC include)
target_compile_options(harris_stream_model PRIVATE -Wall -Wextra -Wpedantic -Wconversion -Wshadow)

find_package(PkgConfig QUIET)
if(PkgConfig_FOUND)
  pkg_check_modules(SYSTEMC QUIET IMPORTED_TARGET systemc)
endif()
if(SYSTEMC_FOUND)
  add_library(harris_systemc generated/model/harris_systemc.cpp)
  target_include_directories(harris_systemc PUBLIC include generated/model generated/include)
  target_link_libraries(harris_systemc PUBLIC harris_stream_model PkgConfig::SYSTEMC)
  target_compile_options(harris_systemc PRIVATE -Wall -Wextra -Wpedantic -Wconversion -Wshadow)

  add_executable(harris_systemc_test tests/harris_systemc_test.cpp)
  target_link_libraries(harris_systemc_test PRIVATE harris_systemc harris_reference)
  target_compile_options(harris_systemc_test PRIVATE -Wall -Wextra -Wpedantic -Wconversion -Wshadow)
endif()

add_executable(harris_reference_test tests/harris_reference_test.cpp)
target_link_libraries(harris_reference_test PRIVATE harris_reference)
target_compile_options(harris_reference_test PRIVATE -Wall -Wextra -Wpedantic -Wconversion -Wshadow)

add_executable(harris_stream_model_test tests/harris_stream_model_test.cpp)
target_link_libraries(harris_stream_model_test PRIVATE harris_reference harris_stream_model)
target_compile_options(harris_stream_model_test PRIVATE -Wall -Wextra -Wpedantic -Wconversion -Wshadow)

add_executable(harris_demo tools/harris_demo.cpp)
target_link_libraries(harris_demo PRIVATE harris_reference)

add_executable(harris_benchmark tools/harris_benchmark.cpp)
target_link_libraries(harris_benchmark PRIVATE harris_reference)

enable_testing()
add_test(NAME harris_reference COMMAND harris_reference_test)
add_test(NAME harris_stream_model COMMAND harris_stream_model_test)
add_test(NAME generated_files_current
         COMMAND ${CMAKE_COMMAND} -E env python3 ${CMAKE_SOURCE_DIR}/tools/generate.py --check)
if(SYSTEMC_FOUND)
  add_test(NAME harris_systemc COMMAND harris_systemc_test)
endif()
