/* ============================================================
 * funciones.c  -  PARTE EN C del proyecto hibrido
 * Proyecto Unidad 4: Estacion de monitoreo (simulado con USB)
 * Lenguajes de Interfaz (SCC-1014) - TecNM Culiacan
 *
 * El programa principal esta en ensamblador (Estacion.asm): detecta
 * la unidad, maneja estados, colores, archivos y errores. Este
 * modulo en C solo PROCESA TEXTO: no usa la libreria estandar ni la
 * API de Windows, solo recibe direcciones de buffers y trabaja
 * sobre ellos.
 *
 * Convencion: __cdecl. El ensamblador mete los parametros a la pila
 * (de derecha a izquierda), el resultado regresa en EAX y quien
 * llama (el ensamblador) limpia la pila. Con "PROTO C" MASM agrega
 * el guion bajo a los nombres (BuscarValor -> _BuscarValor).
 * ============================================================ */

#ifdef __cplusplus
extern "C" {
#endif

/* BuscarValor: busca una linea que EMPIECE con "clave" (por ejemplo
 * "SITIO=") y copia lo que va despues del "=" hasta el fin de linea.
 *   Regresa: cuantos caracteres copio (puede ser 0), o -1 si no
 *            encontro la clave. Deja un 0 al final de destino
 *            (destino debe medir al menos maximo+1 bytes).        */
int __cdecl BuscarValor(const char *texto, const char *clave,
                        char *destino, int maximo)
{
    const char *linea = texto;
    const char *c;
    const char *v;
    int n;

    while (*linea) {
        c = clave;
        v = linea;
        while (*c && *v == *c) {            /* comparar la clave */
            c++;
            v++;
        }
        if (*c == 0) {                      /* la linea empieza con la clave */
            n = 0;
            while (n < maximo && *v && *v != '\r' && *v != '\n')
                destino[n++] = *v++;
            destino[n] = 0;
            return n;
        }
        while (*linea && *linea != '\n')    /* pasar a la siguiente linea */
            linea++;
        if (*linea == '\n')
            linea++;
    }
    return -1;
}

/* TextoAEntero: convierte digitos ASCII a entero sin signo.
 * Se detiene en el primer caracter que no sea digito.              */
unsigned int __cdecl TextoAEntero(const char *texto)
{
    unsigned int valor = 0;
    while (*texto >= '0' && *texto <= '9') {
        valor = valor * 10 + (unsigned int)(*texto - '0');
        texto++;
    }
    return valor;
}

/* SaltarEncabezado: regresa la direccion justo despues de la primera
 * linea del texto (o del 0 final si no hay salto de linea).        */
const char * __cdecl SaltarEncabezado(const char *texto)
{
    while (*texto) {
        if (*texto++ == '\n')
            break;
    }
    return texto;
}

/* LeerLectura: toma la siguiente fila del CSV.
 *   Salta saltos de linea y espacios, copia la fila a "destino"
 *   (maximo caracteres, con 0 al final) y regresa la direccion donde
 *   debe continuar la lectura. Regresa 0 (NULL) si ya no hay filas. */
const char * __cdecl LeerLectura(const char *texto, char *destino, int maximo)
{
    int n = 0;

    while (*texto == '\r' || *texto == '\n' || *texto == ' ')
        texto++;
    if (*texto == 0)
        return 0;

    while (n < maximo && *texto && *texto != '\r' && *texto != '\n')
        destino[n++] = *texto++;
    destino[n] = 0;

    while (*texto && *texto != '\r' && *texto != '\n')   /* resto de la fila */
        texto++;
    return texto;
}

/* ArmarEncabezado: escribe "sitio,numero,temperatura_c\r\n" en destino.
 *   Regresa cuantos bytes escribio.                                 */
int __cdecl ArmarEncabezado(char *destino)
{
    static const char enc[] = "sitio,numero,temperatura_c\r\n";
    int n = 0;
    while (enc[n]) {
        destino[n] = enc[n];
        n++;
    }
    return n;
}

/* ArmarFila: escribe "sitio,numero,temperatura\r\n" en destino.
 *   Regresa cuantos bytes escribio (para avanzar el buffer).        */
int __cdecl ArmarFila(char *destino, const char *sitio,
                      unsigned int numero, const char *temp)
{
    unsigned int div = 1;
    int n = 0;

    while (*sitio)
        destino[n++] = *sitio++;
    destino[n++] = ',';

    while (numero / div >= 10)              /* numero -> texto decimal */
        div *= 10;
    while (div) {
        destino[n++] = (char)('0' + (numero / div) % 10);
        div /= 10;
    }
    destino[n++] = ',';

    while (*temp)
        destino[n++] = *temp++;
    destino[n++] = '\r';
    destino[n++] = '\n';
    return n;
}

#ifdef __cplusplus
}
#endif
