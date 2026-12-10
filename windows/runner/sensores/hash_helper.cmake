# Escribe en SALIDA un header con el SHA-256 de ENTRADA (monitor_sensores.exe).
# La app lo incrusta (sha256_sensores.cpp) y lo compara antes de lanzar el
# helper con UAC. Sólo reescribe el header si el hash cambió.
file(SHA256 "${ENTRADA}" _hash)
set(_contenido "// Generado por hash_helper.cmake: no editar.\n#define MONITOR_SHA256_SENSORES \"${_hash}\"\n")
if(EXISTS "${SALIDA}")
  file(READ "${SALIDA}" _anterior)
  if(_anterior STREQUAL _contenido)
    return()
  endif()
endif()
file(WRITE "${SALIDA}" "${_contenido}")
