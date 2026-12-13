cmake_minimum_required(VERSION 3.20)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "bandeja.cpp"
  "flutter_window.cpp"
  "main.cpp"
  "notificaciones.cpp"
  "sha256_sensores.cpp"
  "${CMAKE_CURRENT_BINARY_DIR}/generado/$<CONFIG>/sha256_sensores.h"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")
# C++/WinRT (avisos) con C++17 usa <experimental/coroutine>: MSVC 14.5x lo rechaza salvo con esta definición.
target_compile_definitions(${BINARY_NAME} PRIVATE "_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
# MonitorAbrirElevado (sha256_sensores.cpp): ShellExecuteExW y CoInitializeEx.
target_link_libraries(${BINARY_NAME} PRIVATE "shell32.lib" "ole32.lib")
# C++/WinRT del Windows SDK para los toasts (notificaciones.cpp).
target_link_libraries(${BINARY_NAME} PRIVATE "windowsapp.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

# SHA-256 del helper de sensores incrustado en la app (sha256_sensores.cpp lo
# exporta como MonitorSha256Sensores). Antes de lanzar monitor_sensores.exe con
# UAC, la app lo compara con el archivo que está a su lado. Se regenera cada
# vez que el helper se vuelve a enlazar. Va en una carpeta por configuración:
# con una sola, compilar Debug dejaba su hash en la Release siguiente y la app
# se negaba a lanzar el helper. (Las expresiones en OUTPUT piden CMake 3.20.)
add_custom_command(
  OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/generado/$<CONFIG>/sha256_sensores.h"
  COMMAND ${CMAKE_COMMAND}
    "-DENTRADA=$<TARGET_FILE:monitor_sensores>"
    "-DSALIDA=${CMAKE_CURRENT_BINARY_DIR}/generado/$<CONFIG>/sha256_sensores.h"
    -P "${CMAKE_CURRENT_SOURCE_DIR}/sensores/hash_helper.cmake"
  DEPENDS monitor_sensores "${CMAKE_CURRENT_SOURCE_DIR}/sensores/hash_helper.cmake"
  COMMENT "SHA-256 de monitor_sensores.exe"
  VERBATIM)
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/generado/$<CONFIG>")
# Exportar una función hace que el enlazador deje una .lib y una .exp: van a
# otra carpeta para que no terminen en el paquete (runner/<config>/).
set_target_properties(${BINARY_NAME} PROPERTIES
  ARCHIVE_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/importacion")

# === Helper de sensores (PawnIO) ===
# monitor_sensores.exe lee los grados del procesador con PawnIO (si el usuario
# lo instaló) y los publica en memoria compartida. Subsistema WIN32: la tarea
# programada lo arranca sin abrir una consola; --diagnostico escribe en la
# consola de quien lo lanzó o en la salida redirigida.
add_executable(monitor_sensores WIN32
  "sensores/main.cpp"
  "sensores/pawnio.cpp"
  "sensores/cpu_temp.cpp"
  "sensores/compartida.cpp"
  "sensores/tarea.cpp"
  "sensores/verificacion.cpp"
  "sensores/monitor_sensores.exe.manifest"
)
apply_standard_settings(monitor_sensores)
target_compile_options(monitor_sensores PRIVATE /utf-8)
target_compile_definitions(monitor_sensores PRIVATE "NOMINMAX")
target_link_libraries(monitor_sensores PRIVATE
  "taskschd.lib" "ole32.lib" "oleaut32.lib" "advapi32.lib" "shell32.lib"
  "bcrypt.lib")
# El nivel de ejecución (asInvoker) lo da el manifiesto propio.
target_link_options(monitor_sensores PRIVATE "/MANIFESTUAC:NO")
# Contra la carga de DLL plantadas: --instalar corre elevado desde la carpeta
# de la app, que el usuario puede escribir. CRT estático (sin VCRUNTIME ni
# MSVCP al lado del exe) y DependentLoadFlags = LOAD_LIBRARY_SEARCH_SYSTEM32
# (0x800) para las importaciones estáticas; main.cpp además llama a
# SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32) primero. Sólo para
# este exe: monitor_sistema (la app Flutter) no cambia. CMP0091 queda en OLD
# (project() va antes de cmake_policy), así que MSVC_RUNTIME_LIBRARY no
# aplica: la opción /MT[d] va después de la /MD[d] de las banderas por
# defecto y es la que vale.
target_compile_options(monitor_sensores PRIVATE
  "$<IF:$<CONFIG:Debug>,/MTd,/MT>")
target_link_options(monitor_sensores PRIVATE "/DEPENDENTLOADFLAG:0x800")

# Pruebas de las funciones puras del helper, del SHA-256 de los módulos y del
# control de dueño de los objetos con nombre. Van a una carpeta propia para que
# no queden en el paquete (runner/<config>/ es la carpeta que se instala).
add_executable(monitor_sensores_pruebas
  "sensores/pruebas.cpp"
  "sensores/cpu_temp.cpp"
  "sensores/compartida.cpp"
  "sensores/verificacion.cpp"
)
apply_standard_settings(monitor_sensores_pruebas)
target_compile_options(monitor_sensores_pruebas PRIVATE /utf-8)
target_compile_definitions(monitor_sensores_pruebas PRIVATE "NOMINMAX")
target_link_libraries(monitor_sensores_pruebas PRIVATE
  "advapi32.lib" "bcrypt.lib")
set_target_properties(monitor_sensores_pruebas PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/pruebas")
