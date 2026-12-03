PROYECTO UNIDAD 4 - VERSION HIBRIDA (ENSAMBLADOR PRINCIPAL + C)

Archivos
  Estacion.asm   Programa principal en MASM x86 (Irvine32): main, deteccion de la
                 unidad (GetLogicalDrives + bits), estados, Gotoxy/SetTextColor,
                 archivos de Windows, errores.
  funciones.c    Parte en C: solo procesa texto (SITIO=, INTERVALO_MS=, filas del
                 CSV, armado de resultados.csv). No usa la libreria estandar.
  sensor.ini, lecturas.csv   Archivos de prueba (van en la raiz de la USB).

Visual Studio (usa tu proyecto de clase con Irvine32, plataforma x86)
  1. Quita del proyecto el .asm que tenga su propio main (solo debe haber un main).
  2. Agrega Estacion.asm y funciones.c (Archivos de origen > Agregar > Elemento existente).
  3. Dependencias de compilacion > Personalizaciones de compilacion: masm marcado.
     Estacion.asm debe ser "Microsoft Macro Assembler".
  4. Clic derecho en funciones.c > Propiedades (Todas las configuraciones):
       C/C++ > Generacion de codigo > Comprobaciones basicas en tiempo de ejecucion = Predeterminado
       C/C++ > Generacion de codigo > Comprobacion de seguridad del bufer = No (/GS-)
       C/C++ > Encabezados precompilados = No usar
       C/C++ > Avanzadas > Compilar como = Compilar como codigo C (/TC)
  5. Proyecto > Propiedades > Vinculador > Avanzadas > Image Has Safe Exception
     Handlers = No (si marca LNK2026).
  6. Compilar (Ctrl+Shift+B) y ejecutar.

Por que esas opciones: el programa arranca en el main de ensamblador, sin el codigo
de inicio de C. Por eso funciones.c no debe depender de la libreria estandar.

Convencion: cdecl. El ensamblador declara las funciones con PROTO C y las llama con
INVOKE; los parametros van por la pila, el resultado regresa en EAX y MASM limpia la pila.
