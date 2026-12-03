; ============================================================
; Estacion.asm  -  PROGRAMA PRINCIPAL en ensamblador (MASM x86, Irvine32)
; Proyecto Unidad 4: Estacion de monitoreo (simulado con USB)
; Lenguajes de Interfaz (SCC-1014) - TecNM Culiacan
;
; Programacion hibrida ensamblador + C:
;   ensamblador (este archivo) -> main, deteccion de la unidad con
;       GetLogicalDrives y operaciones de bits, estados, Gotoxy y
;       SetTextColor, archivos de Windows (CreateFile, ReadFile,
;       WriteFile, CloseHandle), comprobacion de errores y mensajes.
;   C (funciones.c) -> procesamiento de TEXTO: buscar SITIO= e
;       INTERVALO_MS= en sensor.ini, convertir texto a numero,
;       sacar cada temperatura de lecturas.csv y armar las filas
;       de resultados.csv.
;
; Las funciones en C usan la convencion cdecl: se declaran con
; "PROTO C", se llaman con INVOKE (MASM mete los parametros a la
; pila y la limpia) y el resultado regresa en EAX.
; ============================================================

INCLUDE Irvine32.inc

; ---------- Funciones escritas en C (funciones.c) ----------
BuscarValor      PROTO C, texto:PTR BYTE, clave:PTR BYTE, destino:PTR BYTE, maximo:DWORD
TextoAEntero     PROTO C, texto:PTR BYTE
SaltarEncabezado PROTO C, texto:PTR BYTE
LeerLectura      PROTO C, texto:PTR BYTE, destino:PTR BYTE, maximo:DWORD
ArmarEncabezado  PROTO C, destino:PTR BYTE
ArmarFila        PROTO C, destino:PTR BYTE, sitio:PTR BYTE, numero:DWORD, temp:PTR BYTE

; ---------- API de Windows que Irvine32.inc no declara ----------
GetLogicalDrives PROTO

; ---------- Constantes ----------
TAM_INI         EQU 256
TAM_CSV         EQU 2048
TAM_OUT         EQU 16384
FILA_ESTADO     EQU 2                 ; renglon donde se escribe todo

; Para CreateFile (nombres propios para no chocar con Irvine32.inc)
ACC_LEER        EQU 80000000h         ; GENERIC_READ
ACC_ESCRIBIR    EQU 40000000h         ; GENERIC_WRITE
COMP_LEER       EQU 1                 ; FILE_SHARE_READ
ABRIR_EXISTE    EQU 3                 ; OPEN_EXISTING
CREAR_SIEMPRE   EQU 2                 ; CREATE_ALWAYS
ATR_NORMAL      EQU 80h               ; FILE_ATTRIBUTE_NORMAL
SIN_HANDLE      EQU -1                ; INVALID_HANDLE_VALUE

; Colores (texto + fondo * 16), con los nombres de Irvine32.inc
COLOR_ESPERA    = lightGray + (black * 16)    ; gris claro sobre negro
COLOR_USB       = cyan + (black * 16)         ; cian sobre negro
COLOR_LEYENDO   = white + (blue * 16)         ; blanco sobre azul
COLOR_LECTURA   = lightGreen + (black * 16)   ; verde claro sobre negro
COLOR_ERROR     = lightRed + (black * 16)     ; rojo claro sobre negro

.data
; ---------- Rutas (la letra X se reemplaza por la letra real) ----------
pathIni     BYTE "X:\sensor.ini",0
pathCsv     BYTE "X:\lecturas.csv",0
pathRes     BYTE "X:\resultados.csv",0

; ---------- Mensajes ----------
msgEspera   BYTE "Esperando memoria USB...",0
msgUsb      BYTE "USB detectada: ",0
msgLeyendo  BYTE "Leyendo archivo...",0
msgLect     BYTE "Lectura ",0
msgDosPtos  BYTE ": ",0
msgGrados   BYTE " C",0
msgFin      BYTE "Proceso terminado. Puede retirar la USB.",0
msgErrCsv   BYTE "Error al abrir lecturas.csv",0
msgErrRes   BYTE "Error al escribir resultados.csv",0
blancos     BYTE 70 DUP(' '),0        ; para limpiar el campo completo

; ---------- Claves que se buscan en sensor.ini ----------
claveSitio  BYTE "SITIO=",0
claveInt    BYTE "INTERVALO_MS=",0

; ---------- Buffers ----------
bufIni      BYTE TAM_INI DUP(0)
bufCsv      BYTE TAM_CSV DUP(0)
bufOut      BYTE TAM_OUT DUP(0)
sitio       BYTE 32 DUP(0)
valorInt    BYTE 16 DUP(0)
tempTxt     BYTE 16 DUP(0)

; ---------- Variables ----------
intervalo   DWORD 2000
estado      DWORD 0                   ; 0 = esperando, 1 = sesion hecha
unidadUsada DWORD 0                   ; numero de bit de la USB en uso
longOut     DWORD 0                   ; bytes armados en bufOut
contador    DWORD 0                   ; numero de lectura
punteroCsv  DWORD 0                   ; por donde va la lectura del CSV
punteroFila DWORD 0                   ; donde se escribe la siguiente fila
unidades    DWORD 0                   ; resultado de GetLogicalDrives
mascara     DWORD 0                   ; unidades sin A: y B:
bitActual   DWORD 0

.code

; ------------------------------------------------------------
; Mensaje: limpia el renglon de estado y escribe un mensaje.
;   Entrada: EAX = color (texto + fondo*16), EDX = texto (OFFSET)
; ------------------------------------------------------------
Mensaje PROC
    push edx                          ; guardar el texto
    push eax                          ; guardar el color

    mov  eax, COLOR_ESPERA            ; SetTextColor antes de escribir
    call SetTextColor
    mov  dh, FILA_ESTADO              ; Gotoxy: DH = renglon, DL = columna
    mov  dl, 0
    call Gotoxy
    mov  edx, OFFSET blancos          ; borrar todo el campo
    call WriteString
    mov  dh, FILA_ESTADO
    mov  dl, 0
    call Gotoxy

    pop  eax                          ; color del mensaje
    call SetTextColor
    pop  edx                          ; texto del mensaje
    call WriteString
    ret
Mensaje ENDP

; ------------------------------------------------------------
; LeerArchivo: abre, lee y cierra un archivo.
;   Entrada: ruta, buffer, maximo (bytes que se piden)
;   Salida : EAX = bytes leidos, o -1 si hubo error.
;            Deja un 0 despues de los bytes entregados.
; ------------------------------------------------------------
LeerArchivo PROC USES ebx, ruta:PTR BYTE, buffer:PTR BYTE, maximo:DWORD
    LOCAL hArch:DWORD, leidos:DWORD

    mov  leidos, 0
    INVOKE CreateFile, ruta, ACC_LEER, COMP_LEER, 0, ABRIR_EXISTE, ATR_NORMAL, 0
    cmp  eax, SIN_HANDLE
    je   errLeer                      ; no se pudo abrir
    mov  hArch, eax

    INVOKE ReadFile, hArch, buffer, maximo, ADDR leidos, 0
    mov  ebx, eax                     ; guardar el resultado de ReadFile
    INVOKE CloseHandle, hArch         ; siempre se cierra el archivo
    test ebx, ebx
    jz   errLeer                      ; fallo la lectura

    mov  eax, leidos                  ; solo los bytes que entrego ReadFile
    mov  ebx, buffer
    mov  BYTE PTR [ebx + eax], 0
    ret
errLeer:
    mov  eax, -1
    ret
LeerArchivo ENDP

; ------------------------------------------------------------
; EscribirArchivo: crea (o reemplaza), escribe y cierra un archivo.
;   Entrada: ruta, buffer, longitud (bytes que se deben guardar)
;   Salida : EAX = 1 si se guardaron todos los bytes, 0 si hubo error.
; ------------------------------------------------------------
EscribirArchivo PROC USES ebx, ruta:PTR BYTE, buffer:PTR BYTE, longitud:DWORD
    LOCAL hArch:DWORD, escritos:DWORD

    mov  escritos, 0
    INVOKE CreateFile, ruta, ACC_ESCRIBIR, 0, 0, CREAR_SIEMPRE, ATR_NORMAL, 0
    cmp  eax, SIN_HANDLE
    je   errEscribir
    mov  hArch, eax

    INVOKE WriteFile, hArch, buffer, longitud, ADDR escritos, 0
    mov  ebx, eax                     ; guardar el resultado de WriteFile
    INVOKE CloseHandle, hArch         ; se cierra aunque haya fallado
    test ebx, ebx
    jz   errEscribir

    mov  eax, escritos                ; comprobar que se guardaron los bytes previstos
    cmp  eax, longitud
    jne  errEscribir
    mov  eax, 1
    ret
errEscribir:
    xor  eax, eax
    ret
EscribirArchivo ENDP

; ------------------------------------------------------------
; ProcesarUSB: revisa una unidad y, si tiene perfil, corre la sesion.
;   Entrada: letra = letra de la unidad ('A'..'Z')
;   Si no tiene sensor.ini valido no hace nada (sigue esperando).
; ------------------------------------------------------------
ProcesarUSB PROC letra:DWORD
    mov  eax, letra                   ; poner la letra real en las rutas
    mov  pathIni, al
    mov  pathCsv, al
    mov  pathRes, al

    ; ---- Etapa 2: buscar sensor.ini ----
    INVOKE LeerArchivo, OFFSET pathIni, OFFSET bufIni, TAM_INI - 1
    cmp  eax, -1
    je   finSinPerfil

    INVOKE BuscarValor, OFFSET bufIni, OFFSET claveSitio, OFFSET sitio, 31      ; <-- C
    cmp  eax, 1
    jl   finSinPerfil                 ; sin SITIO= (o vacio): no es un perfil

    INVOKE BuscarValor, OFFSET bufIni, OFFSET claveInt, OFFSET valorInt, 15     ; <-- C
    cmp  eax, 1
    jl   finSinPerfil

    INVOKE TextoAEntero, OFFSET valorInt                                        ; <-- C
    mov  intervalo, eax
    cmp  eax, 0
    jne  intervaloOk
    mov  intervalo, 1000              ; por si viene en 0
intervaloOk:

    ; Perfil valido: esta sesion queda ligada a esta unidad
    mov  eax, letra
    sub  eax, 'A'
    mov  unidadUsada, eax
    mov  estado, 1

    ; ---- Mensaje: USB detectada: <sitio> ----
    mov  eax, COLOR_USB
    mov  edx, OFFSET msgUsb
    call Mensaje
    mov  edx, OFFSET sitio
    call WriteString
    mov  eax, 1200
    call Delay

    ; ---- Etapa 3: abrir lecturas.csv ----
    mov  eax, COLOR_LEYENDO
    mov  edx, OFFSET msgLeyendo
    call Mensaje
    mov  eax, 1200
    call Delay

    INVOKE LeerArchivo, OFFSET pathCsv, OFFSET bufCsv, TAM_CSV - 1
    cmp  eax, -1
    jne  csvAbierto
    mov  eax, COLOR_ERROR             ; estado = 1: el error se queda hasta retirar la USB
    mov  edx, OFFSET msgErrCsv
    call Mensaje
    ret
csvAbierto:

    ; ---- Saltar la linea de encabezado y preparar resultados.csv ----
    INVOKE SaltarEncabezado, OFFSET bufCsv                                      ; <-- C
    mov  punteroCsv, eax
    INVOKE ArmarEncabezado, OFFSET bufOut                                       ; <-- C
    mov  longOut, eax
    mov  contador, 0

    ; ---- Etapa 4: mostrar cada lectura ----
cicloLecturas:
    INVOKE LeerLectura, punteroCsv, OFFSET tempTxt, 15                          ; <-- C
    cmp  eax, 0
    je   finLecturas                  ; se acabo el archivo
    mov  punteroCsv, eax
    cmp  longOut, TAM_OUT - 100       ; que no se desborde bufOut
    ja   finLecturas
    inc  contador

    mov  eax, COLOR_LECTURA           ; "Lectura N: valor C" en el mismo renglon
    mov  edx, OFFSET msgLect
    call Mensaje
    mov  eax, contador
    call WriteDec
    mov  edx, OFFSET msgDosPtos
    call WriteString
    mov  edx, OFFSET tempTxt
    call WriteString
    mov  edx, OFFSET msgGrados
    call WriteString

    mov  eax, OFFSET bufOut           ; agregar la fila: sitio,numero,temperatura
    add  eax, longOut
    mov  punteroFila, eax
    INVOKE ArmarFila, punteroFila, OFFSET sitio, contador, OFFSET tempTxt       ; <-- C
    add  longOut, eax

    mov  eax, intervalo               ; esperar INTERVALO_MS
    call Delay
    jmp  cicloLecturas
finLecturas:

    ; ---- Etapa 5: guardar resultados.csv ----
    INVOKE EscribirArchivo, OFFSET pathRes, OFFSET bufOut, longOut
    test eax, eax
    jnz  escrituraOk
    mov  eax, COLOR_ERROR
    mov  edx, OFFSET msgErrRes
    call Mensaje
    ret
escrituraOk:
    mov  eax, COLOR_LECTURA
    mov  edx, OFFSET msgFin
    call Mensaje
finSinPerfil:
    ret
ProcesarUSB ENDP

; ------------------------------------------------------------
; Programa principal
; ------------------------------------------------------------
main PROC
    call Clrscr
    mov  eax, COLOR_ESPERA
    mov  edx, OFFSET msgEspera
    call Mensaje

cicloPrincipal:
    INVOKE GetLogicalDrives           ; un bit encendido = una letra de unidad
    mov  unidades, eax

    cmp  estado, 0
    jne  esperarRetiro

    ; ---- Estado 0: revisar las unidades presentes (se ignoran A: y B:) ----
    ; Se reintenta en cada ciclo porque Windows tarda un instante en dejar
    ; listo el contenido de una USB recien conectada.
    and  eax, 0FFFFFFFCh              ; apagar los bits 0 y 1 (A: y B:)
    mov  mascara, eax
    mov  bitActual, 0

buscarBit:
    mov  ecx, bitActual
    cmp  ecx, 26                      ; solo existen letras A..Z
    jae  pausa
    bt   mascara, ecx                 ; CF = bit numero ECX de la mascara
    jnc  sigBit
    mov  eax, 'A'                     ; bit -> letra
    add  eax, ecx
    INVOKE ProcesarUSB, eax
    cmp  estado, 1
    je   pausa                        ; ya se proceso una USB
sigBit:
    inc  bitActual
    jmp  buscarBit

    ; ---- Estado 1: esperar a que retiren la USB ----
esperarRetiro:
    mov  ecx, unidadUsada
    bt   unidades, ecx                ; sigue encendido el bit de esa unidad?
    jc   pausa
    mov  estado, 0
    mov  eax, COLOR_ESPERA
    mov  edx, OFFSET msgEspera
    call Mensaje

pausa:
    mov  eax, 300                     ; revisar cada 300 ms
    call Delay
    jmp  cicloPrincipal
main ENDP

END main
