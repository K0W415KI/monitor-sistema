# Se corre en el paso de instalación (install(SCRIPT)): copia los módulos de
# PawnIO a <app>/pawnio-modulos sólo si su SHA-256 es el de PawnIO.Modules
# 0.2.12 (el mismo que fijan el helper y lib/sensores/pawnio.dart). Si no
# coincide, la compilación falla. Variables: PAWNIO_ORIGEN y PAWNIO_DESTINO.
set(_esperados
  "IntelMSR.bin=30a5a302283de1e080dfee99e686eca91d7e53e911095cb91a320fb961f1ce12"
  "AMDFamily17.bin=dae74615761b78bdf064dfb3e136252ddcc6fc727d88f14738d0e5800d427a91")
foreach(_par IN LISTS _esperados)
  string(REPLACE "=" ";" _par "${_par}")
  list(GET _par 0 _archivo)
  list(GET _par 1 _hash)
  file(SHA256 "${PAWNIO_ORIGEN}/${_archivo}" _real)
  if(NOT _real STREQUAL _hash)
    message(FATAL_ERROR "El módulo de PawnIO ${_archivo} no coincide con el SHA-256 esperado (${_real}).")
  endif()
endforeach()
file(MAKE_DIRECTORY "${PAWNIO_DESTINO}")
file(COPY
  "${PAWNIO_ORIGEN}/IntelMSR.bin"
  "${PAWNIO_ORIGEN}/AMDFamily17.bin"
  "${PAWNIO_ORIGEN}/COPYING"
  "${PAWNIO_ORIGEN}/LEEME.txt"
  DESTINATION "${PAWNIO_DESTINO}")
