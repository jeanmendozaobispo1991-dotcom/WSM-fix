# Arreglo: WSM 0.2.8 se queda en 42 % ("WSM couldn't take control of the macOS installer")

Relacionado con los issues de mxhm11cr/WSM #260, #268 y #270, y con el borrador PR #267.

## Causa

Al arrancar el instalador, el modo de recuperación de macOS Tahoe muestra primero un **selector de idioma**.
WSM 0.2.8 no lo contesta: da el arranque por terminado en cuanto la pantalla deja de estar negra y luego
manda Esc, Shift+Cmd+T y clics en el menú Utilidades. Mientras el selector está en pantalla no hay barra
de menús, así que la Terminal nunca se abre. Tras 4 intentos aparece el error.

La captura `tests/fixtures/recovery/language_picker_tahoe_1280x800.ppm` es la pantalla real que WSM tenía
delante al fallar. Corresponde a una laptop con Intel UHD (Vulkan 1.2), con gráficos compatibles VMware
SVGA y una resolución de 1280x800 (16:10). El PR #267 solo contempla el diseño 16:9, así que no cubriría
este caso.

## Opción 1: script para WSM 0.2.8 sin compilar nada

`skip-language-picker.ps1` vigila la pantalla de la máquina virtual por su socket QMP. Cuando ve el
selector, pulsa Enter (y, si hace falta, hace clic en la flecha). No modifica ningún archivo de WSM.

1. Abre PowerShell en la carpeta del script.
2. Ejecuta: `powershell -ExecutionPolicy Bypass -File .\skip-language-picker.ps1`
3. Pulsa **Reintentar** en WSM y deja las dos ventanas abiertas.

Necesita Windows 10 1803 o posterior, por los sockets AF_UNIX.

## Opción 2: arreglo en el código

- `src/wsm-runtime/include/wsm/language_picker.hpp`: detecta el selector por sus colores (globo azul
  sobre una lista con la fila seleccionada en azul oscuro). Funciona sin depender de la resolución y
  calcula dónde está la flecha a partir del tamaño de la lista.
- `src/wsm-runtime/src/provisioner.cpp`: `dismiss_language_picker()` se ejecuta antes de cada intento
  de abrir la Terminal. Pide dos fotogramas iguales antes de actuar, pulsa Enter y, si el selector sigue
  ahí, hace clic en la flecha.
- `tests/wsm_language_picker_tests.cpp`: pruebas con la captura real, con versiones escaladas a 16:9
  y a un tamaño menor, y con pantallas que no son el selector. Además, ninguna de las 21 capturas del
  asistente de configuración que ya trae el proyecto se reconoce por error como selector.

Para usar esta opción hay que compilar WSM en Windows con MSVC y el resto de dependencias del proyecto
(ver `CMakeLists.txt` y `scripts/`). La forma prevista es proponerlo como PR al repositorio original.

## Estado de las pruebas

- La detección se probó en C++ (g++) y en C# (Mono, C# 5) con la captura real y con las capturas del
  proyecto.
- El protocolo QMP del script se probó contra un servidor QMP simulado.
- **Falta probarlo en Windows con una instalación real de WSM.** Ni el script ni el cambio en
  `provisioner.cpp` se han ejecutado todavía contra una máquina virtual de verdad.

Basado en WSM 0.2.8 (Apache-2.0) de https://github.com/mxhm11cr/WSM.
