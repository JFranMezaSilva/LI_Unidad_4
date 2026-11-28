
; Proyecto Unidad 4: Estacion de monitoreo (simulado con USB)
; Lenguajes de Interfaz (SCC-1014) - TecNM Culiacan
; MASM x86 32 bits + libreria Irvine32
;   1. Cada 300 ms pregunta a Windows que unidades existen
;      (GetLogicalDrives). Un bit encendido = una letra de unidad.
;   2. Si aparece una unidad nueva, busca sensor.ini en su raiz.
;   3. Si lo encuentra, lee SITIO e INTERVALO_MS.
;   4. Lee lecturas.csv, muestra cada temperatura en el mismo
;      renglon y arma el texto de resultados.csv en memoria.
;   5. Guarda resultados.csv en la misma USB.
;   6. Espera a que se retire la USB para volver a empezar.


.386
.model flat, stdcall
.stack 4096

INCLUDE Irvine32.inc
includelib kernel32.lib

; Funciones de Windows que usamos (nombre decorado stdcall)
EXTERN GetLogicalDrives@0:PROC
EXTERN GetFileAttributesA@4:PROC
EXTERN CreateFileA@28:PROC
EXTERN ReadFile@20:PROC
EXTERN WriteFile@20:PROC
EXTERN CloseHandle@4:PROC
EXTERN Sleep@4:PROC

; Colores (texto + fondo*16)
COLOR_GRIS     = lightGray + (black * 16)
COLOR_CIAN     = cyan      + (black * 16)
COLOR_LEYENDO  = white     + (blue  * 16)
COLOR_VERDE    = lightGreen + (black * 16)
COLOR_ROJO     = lightRed  + (black * 16)

FILA_ESTADO = 2          ; renglon de la consola donde se escribe todo

.data
; --- Rutas (la letra X se reemplaza por la letra real de la USB) ---
pathIni   BYTE "X:\sensor.ini",0
pathCsv   BYTE "X:\lecturas.csv",0
pathRes   BYTE "X:\resultados.csv",0

; --- Textos a buscar dentro de sensor.ini ---
claveSitio BYTE "SITIO=",0
claveInt   BYTE "INTERVALO_MS=",0

; --- Mensajes ---
msgEspera  BYTE "Esperando memoria USB...",0
msgUsb     BYTE "USB detectada: ",0
msgLeyendo BYTE "Leyendo archivo...",0
msgLect    BYTE "Lectura ",0
msgDosP    BYTE ": ",0
msgC       BYTE " C",0
msgFin     BYTE "Proceso terminado. Puede retirar la USB.",0
msgErrCsv  BYTE "Error al abrir lecturas.csv",0
msgErrRes  BYTE "Error al escribir resultados.csv",0
blancos    BYTE 70 DUP(' '),0          ; para limpiar el renglon
encabezado BYTE "sitio,numero,temperatura_c",13,10,0

; --- Buffers ---
bufIni    BYTE 256 DUP(0)              ; contenido de sensor.ini
bufCsv    BYTE 2048 DUP(0)             ; contenido de lecturas.csv
bufOut    BYTE 16384 DUP(0)            ; texto de resultados.csv
sitio     BYTE 32 DUP(0)               ; nombre del sitio
tempTxt   BYTE 16 DUP(0)               ; temperatura actual (como texto)

; --- Variables ---
intervalo     DWORD 2000
prevDrives    DWORD 0                  ; unidades que habia la vez anterior
unidadUsada   DWORD 0                  ; numero de bit de la USB en uso
estado        DWORD 0                  ; 0 = esperando, 1 = sesion hecha (esperar retiro)
letra         BYTE ?
contador      DWORD 0
ptrCsv        DWORD 0
outPtr        DWORD 0
longOut       DWORD 0
bytesLeidos   DWORD 0
bytesEscritos DWORD 0

.code

; ------------------------------------------------------------
; Msg: limpia el renglon de estado y escribe un mensaje.
;   EAX = color, EDX = direccion del texto
; ------------------------------------------------------------
Msg PROC
    push eax
    push edx
    mov  eax, COLOR_GRIS
    call SetTextColor
    mov  dh, FILA_ESTADO
    mov  dl, 0
    call Gotoxy
    mov  edx, OFFSET blancos          ; borra todo el campo
    call WriteString
    mov  dh, FILA_ESTADO
    mov  dl, 0
    call Gotoxy
    pop  edx
    pop  eax
    call SetTextColor                 ; color del mensaje
    call WriteString
    ret
Msg ENDP

; ------------------------------------------------------------
; FindStr: busca "needle" dentro de "hay".
;   Regresa en EAX la posicion justo DESPUES del texto encontrado,
;   o 0 si no lo encuentra.
; ------------------------------------------------------------
FindStr PROC USES esi edi ebx, hay:DWORD, needle:DWORD
    mov  esi, hay
externo:
    cmp  BYTE PTR [esi], 0
    je   noEsta
    mov  edi, needle
    mov  ebx, esi
interno:
    mov  al, [edi]
    cmp  al, 0
    je   siEsta                       ; llegamos al final del needle: coincide
    cmp  al, [ebx]
    jne  siguiente
    inc  edi
    inc  ebx
    jmp  interno
siguiente:
    inc  esi
    jmp  externo
siEsta:
    mov  eax, ebx
    ret
noEsta:
    xor  eax, eax
    ret
FindStr ENDP

; ------------------------------------------------------------
; LeerArchivo: abre, lee y cierra un archivo.
;   Regresa en EAX los bytes leidos, o -1 si hubo error.
;   Deja un 0 al final del texto leido.
; ------------------------------------------------------------
LeerArchivo PROC USES ebx, ruta:DWORD, buffer:DWORD, maximo:DWORD
    LOCAL hArch:DWORD
    ; CreateFileA(ruta, GENERIC_READ, SHARE_READ, 0, OPEN_EXISTING, NORMAL, 0)
    push 0
    push 80h
    push 3
    push 0
    push 1
    push 80000000h
    push ruta
    call CreateFileA@28
    cmp  eax, -1                      ; INVALID_HANDLE_VALUE
    je   fallo
    mov  hArch, eax
    ; ReadFile(handle, buffer, maximo, &bytesLeidos, 0)
    push 0
    push OFFSET bytesLeidos
    push maximo
    push buffer
    push hArch
    call ReadFile@20
    mov  ebx, eax                     ; guardar resultado de ReadFile
    push hArch
    call CloseHandle@4
    test ebx, ebx
    jz   fallo
    mov  eax, bytesLeidos             ; solo se procesan los bytes entregados
    mov  ecx, buffer
    mov  BYTE PTR [ecx + eax], 0
    ret
fallo:
    mov  eax, -1
    ret
LeerArchivo ENDP

; ------------------------------------------------------------
; EscribirArchivo: crea (o reemplaza) un archivo y escribe datos.
;   Regresa EAX = 1 si todo salio bien, 0 si hubo error.
; ------------------------------------------------------------
EscribirArchivo PROC USES ebx, ruta:DWORD, buffer:DWORD, longitud:DWORD
    LOCAL hArch:DWORD
    ; CreateFileA(ruta, GENERIC_WRITE, 0, 0, CREATE_ALWAYS, NORMAL, 0)
    push 0
    push 80h
    push 2
    push 0
    push 0
    push 40000000h
    push ruta
    call CreateFileA@28
    cmp  eax, -1
    je   fallo
    mov  hArch, eax
    ; WriteFile(handle, buffer, longitud, &bytesEscritos, 0)
    push 0
    push OFFSET bytesEscritos
    push longitud
    push buffer
    push hArch
    call WriteFile@20
    mov  ebx, eax
    push hArch
    call CloseHandle@4
    test ebx, ebx
    jz   fallo
    mov  eax, bytesEscritos
    cmp  eax, longitud                ; se guardaron todos los bytes?
    jne  fallo
    mov  eax, 1
    ret
fallo:
    xor  eax, eax
    ret
EscribirArchivo ENDP

; ------------------------------------------------------------
; Ayudas para armar el texto de resultados.csv en bufOut
; ------------------------------------------------------------
AppendChar PROC                       ; AL = caracter
    push edi
    mov  edi, outPtr
    mov  [edi], al
    inc  outPtr
    pop  edi
    ret
AppendChar ENDP

AppendStr PROC                        ; EDX = texto terminado en 0
    push edx
copia:
    mov  al, [edx]
    cmp  al, 0
    je   listo
    call AppendChar
    inc  edx
    jmp  copia
listo:
    pop  edx
    ret
AppendStr ENDP

AppendNum PROC                        ; EAX = numero (se escribe en decimal)
    push ebx
    push ecx
    push edx
    xor  ecx, ecx
    mov  ebx, 10
dividir:
    xor  edx, edx
    div  ebx
    add  dl, '0'
    push edx
    inc  ecx
    test eax, eax
    jnz  dividir
sacar:
    pop  eax
    call AppendChar                   ; AL = digito
    loop sacar
    pop  edx
    pop  ecx
    pop  ebx
    ret
AppendNum ENDP

; ------------------------------------------------------------
; ProcesarUSB: AL = letra de la unidad nueva.
;   Si no tiene sensor.ini no hace nada (sigue esperando).
; ------------------------------------------------------------
ProcesarUSB PROC
    mov  letra, al
    mov  pathIni, al                  ; poner la letra real en las rutas
    mov  pathCsv, al
    mov  pathRes, al

    ; ---- Etapa 2: buscar sensor.ini ----
    INVOKE LeerArchivo, OFFSET pathIni, OFFSET bufIni, 255
    cmp  eax, -1
    je   sinPerfil

    INVOKE FindStr, OFFSET bufIni, OFFSET claveSitio
    test eax, eax
    jz   sinPerfil
    ; copiar el nombre del sitio hasta el fin de linea
    mov  esi, eax
    mov  edi, OFFSET sitio
    mov  ecx, 31
copiaSitio:
    mov  al, [esi]
    cmp  al, 0Dh
    je   finSitio
    cmp  al, 0Ah
    je   finSitio
    cmp  al, 0
    je   finSitio
    mov  [edi], al
    inc  esi
    inc  edi
    loop copiaSitio
finSitio:
    mov  BYTE PTR [edi], 0

    INVOKE FindStr, OFFSET bufIni, OFFSET claveInt
    test eax, eax
    jz   sinPerfil
    ; convertir el numero (texto) a entero
    mov  esi, eax
    xor  eax, eax
digito:
    movzx ebx, BYTE PTR [esi]
    sub  bl, '0'
    cmp  bl, 9
    ja   finNum                       ; no es digito: terminamos
    imul eax, 10
    add  eax, ebx
    inc  esi
    jmp  digito
finNum:
    test eax, eax
    jnz  guardaInt
    mov  eax, 1000                    ; por si viene vacio o en 0
guardaInt:
    mov  intervalo, eax

    ; Perfil valido: esta sesion queda ligada a esta unidad
    movzx eax, letra
    sub  eax, 'A'
    mov  unidadUsada, eax
    mov  estado, 1

    ; ---- Mensaje: USB detectada ----
    mov  eax, COLOR_CIAN
    mov  edx, OFFSET msgUsb
    call Msg
    mov  edx, OFFSET sitio
    call WriteString
    push 1200
    call Sleep@4

    ; ---- Etapa 3: abrir lecturas.csv ----
    mov  eax, COLOR_LEYENDO
    mov  edx, OFFSET msgLeyendo
    call Msg
    push 1200
    call Sleep@4

    INVOKE LeerArchivo, OFFSET pathCsv, OFFSET bufCsv, 2047
    cmp  eax, -1
    jne  csvOk
    mov  eax, COLOR_ROJO
    mov  edx, OFFSET msgErrCsv
    call Msg
    ret                               ; estado=1: se queda en error hasta retirar la USB
csvOk:

    ; ---- Saltar la linea de encabezado ----
    mov  esi, OFFSET bufCsv
saltaEnc:
    mov  al, [esi]
    cmp  al, 0
    je   finEnc
    inc  esi
    cmp  al, 0Ah
    jne  saltaEnc
finEnc:
    mov  ptrCsv, esi
    mov  contador, 0
    mov  outPtr, OFFSET bufOut
    mov  edx, OFFSET encabezado
    call AppendStr

    ; ---- Etapa 4: mostrar cada lectura ----
lectura:
    mov  esi, ptrCsv
saltaBasura:                          ; saltar saltos de linea y espacios
    mov  al, [esi]
    cmp  al, 0Dh
    je   avanza
    cmp  al, 0Ah
    je   avanza
    cmp  al, ' '
    je   avanza
    jmp  hayDato
avanza:
    inc  esi
    jmp  saltaBasura
hayDato:
    cmp  al, 0
    je   finLecturas                  ; se acabo el archivo
    mov  edi, OFFSET tempTxt
    mov  ecx, 15
copiaTemp:
    mov  al, [esi]
    cmp  al, 0
    je   finTemp
    cmp  al, 0Dh
    je   finTemp
    cmp  al, 0Ah
    je   finTemp
    mov  [edi], al
    inc  esi
    inc  edi
    dec  ecx
    jnz  copiaTemp
finTemp:
    mov  BYTE PTR [edi], 0
    mov  ptrCsv, esi
    inc  contador

    ; mostrar "Lectura N: valor C" en el mismo renglon
    mov  eax, COLOR_VERDE
    mov  edx, OFFSET msgLect
    call Msg
    mov  eax, contador
    call WriteDec
    mov  edx, OFFSET msgDosP
    call WriteString
    mov  edx, OFFSET tempTxt
    call WriteString
    mov  edx, OFFSET msgC
    call WriteString

    ; agregar la fila:  sitio,numero,temperatura
    mov  edx, OFFSET sitio
    call AppendStr
    mov  al, ','
    call AppendChar
    mov  eax, contador
    call AppendNum
    mov  al, ','
    call AppendChar
    mov  edx, OFFSET tempTxt
    call AppendStr
    mov  al, 13
    call AppendChar
    mov  al, 10
    call AppendChar

    push intervalo                    ; esperar INTERVALO_MS
    call Sleep@4
    jmp  lectura

    ; ---- Etapa 5: guardar resultados.csv ----
finLecturas:
    mov  eax, outPtr
    sub  eax, OFFSET bufOut
    mov  longOut, eax
    INVOKE EscribirArchivo, OFFSET pathRes, OFFSET bufOut, longOut
    test eax, eax
    jnz  guardadoOk
    mov  eax, COLOR_ROJO
    mov  edx, OFFSET msgErrRes
    call Msg
    ret
guardadoOk:
    mov  eax, COLOR_VERDE
    mov  edx, OFFSET msgFin
    call Msg
sinPerfil:
    ret
ProcesarUSB ENDP

; ------------------------------------------------------------
; Programa principal
; ------------------------------------------------------------
main PROC
    call Clrscr
    mov  eax, COLOR_GRIS
    mov  edx, OFFSET msgEspera
    call Msg

bucle:
    call GetLogicalDrives@0          ; EAX = bits de unidades presentes
    mov  ebx, eax
    cmp  estado, 0
    jne  enSesion

    ; Estado 0: revisar las unidades presentes (se ignoran A: y B:).
    ; Se reintenta en cada ciclo porque Windows tarda un instante
    ; en dejar listo el contenido de una USB recien conectada.
    mov  edx, ebx
    and  edx, 0FFFFFFFCh              ; operacion de bits: apaga los bits 0 y 1
    mov  prevDrives, ebx
    xor  ecx, ecx                     ; ECX = numero de bit (0 = A, 1 = B ...)
revisa:
    cmp  ecx, 26
    jae  pausa
    bt   edx, ecx                     ; este bit es nuevo?
    jnc  siguiente
    push ebx
    push ecx
    push edx
    mov  al, 'A'
    add  al, cl                       ; bit -> letra de unidad
    call ProcesarUSB
    pop  edx
    pop  ecx
    pop  ebx
    cmp  estado, 1                    ; ya se proceso una USB: dejar de revisar
    je   pausa
siguiente:
    inc  ecx
    jmp  revisa

enSesion:
    ; Estado 1: mantener el mensaje final hasta que retiren la USB
    mov  prevDrives, ebx
    mov  ecx, unidadUsada
    bt   ebx, ecx
    jc   pausa                        ; sigue conectada: no hacer nada
    mov  estado, 0                    ; ya la retiraron: volver a esperar
    mov  eax, COLOR_GRIS
    mov  edx, OFFSET msgEspera
    call Msg

pausa:
    push 300                          ; revisar cada 300 ms
    call Sleep@4
    jmp  bucle

    exit
main ENDP
END main