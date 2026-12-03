#!/bin/sh
# crewdeck falso para clean/optimize (R12). Nada real: solo escribe JSON.
#   sin --apply: la vista previa de Tests/Fixtures/crewdeck/macos (código 0)
#   con --apply: según $STUB_APPLY_EXIT
#     0  informe `applied` (algunas hechas, una fallida u omitida)
#     3  todo `skipped` con `needs_privileges` (nada se pudo hacer sin administrador)
#     1  `backend_failed`
#   $STUB_ARGSFILE (opcional): guarda los argumentos de cada llamada (una línea por llamada)
#   $STUB_APPLY_SLEEP (opcional): segundos de espera antes de responder a --apply
d="$(dirname "$0")/../crewdeck/macos"
[ -n "$STUB_ARGSFILE" ] && echo "$*" >> "$STUB_ARGSFILE"
case " $* " in
    *" clean "*) cmd=clean ;;
    *" optimize "*) cmd=optimize ;;
    *) echo "destructive.sh: orden desconocida: $*" >&2; exit 2 ;;
esac
case " $* " in
    *" --apply "*) ;;
    *) cat "$d/$cmd.json"; exit 0 ;;
esac
[ -n "$STUB_APPLY_SLEEP" ] && sleep "$STUB_APPLY_SLEEP"
head='{"schema_version":1,"kind":"'$cmd'","os":"macos","backend":"mole","data":{"mode":"applied"'
case "${STUB_APPLY_EXIT:-0}" in
    0)
        if [ "$cmd" = clean ]; then
            printf '%s,"needs_privileges":true,"total_bytes":8935628800,"items":[%s]}}\n' "$head" \
                '{"id":"system","label":"System","bytes":null,"count":null,"needs_privileges":true,"status":"skipped","detail":"needs_privileges"},{"id":"user_essentials","label":"User essentials","bytes":6531723264,"count":143,"needs_privileges":false,"status":"done","detail":null},{"id":"app_caches","label":"App caches","bytes":2403905536,"count":820,"needs_privileges":false,"status":"done","detail":null},{"id":"browsers","label":"Browsers","bytes":0,"count":553,"needs_privileges":false,"status":"failed","detail":"no se pudo borrar"}'
        else
            printf '%s,"needs_privileges":false,"total_bytes":null,"items":[%s]}}\n' "$head" \
                '{"id":"cache_refresh","label":"Finder Cache Refresh","bytes":null,"count":null,"needs_privileges":false,"status":"done","detail":"applied"},{"id":"prevent_network_dsstore","label":"Prevent Finder .DS_Store","bytes":null,"count":null,"needs_privileges":false,"status":"failed","detail":"defaults write falló"},{"id":"disk_verify","label":"Disk Health","bytes":null,"count":null,"needs_privileges":false,"status":"skipped","detail":"skipped"}'
        fi
        exit 0 ;;
    3)
        printf '%s,"needs_privileges":true,"total_bytes":null,"items":[%s]}}\n' "$head" \
            '{"id":"system","label":"System","bytes":null,"count":null,"needs_privileges":true,"status":"skipped","detail":"needs_privileges"},{"id":"periodic_maintenance","label":"Periodic Maintenance","bytes":null,"count":null,"needs_privileges":true,"status":"skipped","detail":"needs_privileges"}'
        exit 3 ;;
    1)
        cat "$d/error-backend-failed.json"; exit 1 ;;
esac
echo "destructive.sh: STUB_APPLY_EXIT inválido" >&2; exit 2
