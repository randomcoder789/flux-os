cmake_minimum_required(VERSION 3.21)
project(flux-ai VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Core Network Widgets Gui)

add_library(flux-ai-common STATIC src/socketclient.cpp src/socketclient.h)
target_include_directories(flux-ai-common PUBLIC src)
target_link_libraries(flux-ai-common PUBLIC Qt6::Core Qt6::Network)

add_executable(flux-ai-helper src/helper.cpp)
target_link_libraries(flux-ai-helper PRIVATE flux-ai-common Qt6::Core Qt6::Network)

add_executable(flux-ai-client src/client.cpp)
target_link_libraries(flux-ai-client PRIVATE flux-ai-common)

add_executable(flux-ai-context src/context.cpp)
target_link_libraries(flux-ai-context PRIVATE flux-ai-common Qt6::Core Qt6::Network)

add_executable(flux-ai-term-bridge src/termbridge.cpp)
target_link_libraries(flux-ai-term-bridge PRIVATE Qt6::Core)
if(UNIX AND NOT APPLE)
    target_link_libraries(flux-ai-term-bridge PRIVATE util)
endif()

add_executable(flux-ai-inputd src/inputd.cpp)
target_link_libraries(flux-ai-inputd PRIVATE flux-ai-common Qt6::Core Qt6::Network)

add_executable(flux-ai-control src/control.cpp)
target_link_libraries(flux-ai-control PRIVATE flux-ai-common)

add_executable(flux-settings src/settings.cpp)
target_link_libraries(flux-settings PRIVATE Qt6::Widgets Qt6::Gui)

install(TARGETS flux-ai-helper flux-ai-client flux-ai-context flux-ai-term-bridge flux-ai-inputd flux-ai-control flux-settings RUNTIME DESTINATION bin)
