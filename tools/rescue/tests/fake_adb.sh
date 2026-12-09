#!/usr/bin/env bash
# Simula `adb` contra $FAKE_DATA (/data/data/<pkg>) y $FAKE_EXT_DATA/$FAKE_EXT_MEDIA (almacenamiento externo).
# NO es Android: no valida toybox, ColorOS ni el comportamiento real de adb.
mkdir -p "$FAKE_CTL"
printf '%s | %s\n' "$1" "${2:-}" >> "$FAKE_CTL/cmdlog"
cnt() { local f="$FAKE_CTL/$1"; local n=0; [ -f "$f" ] && n=$(cat "$f"); n=$((n+1)); echo $n > "$f"; echo $n; }
flip() { python3 -c "import sys;d=bytearray(open(sys.argv[1],'rb').read());d[10]^=0xFF;sys.stdout.buffer.write(d)" "$1"; }
case "$1" in
	get-state) [ -n "${FAKE_OFFLINE:-}" ] && { echo offline; exit 0; }; echo device; exit 0;;
	shell)
		case "$2" in
			pidof*) n=$(cnt pidof); if [ -n "${FAKE_RUNNING:-}" ] || [ -f "$FAKE_CTL/app_started" ] || { [ -n "${FAKE_RUNNING_AFTER:-}" ] && [ "$n" -gt "$FAKE_RUNNING_AFTER" ]; }; then echo 4242; exit 0; fi; exit 1;;
			"am force-stop"*) echo "$2" >> "$FAKE_CTL/forcestop"; exit 0;;
			"ls -d "*)
				p="${2#ls -d }"; p="${p%% *}"
				case "$p" in
					*/data/*) st="${FAKE_EXT_DATA_STATE:-ok}"; dir="$FAKE_EXT_DATA";;
					*/media/*) st="${FAKE_EXT_MEDIA_STATE:-absent}"; dir="$FAKE_EXT_MEDIA";;
				esac
				case "$st" in
					ok) echo "$p";; absent) echo "ls: $p: No such file or directory";; denied) echo "ls: $p: Permission denied";; empty) ;;
				esac; exit 0;;
			*) echo "total 0"; exit 0;;
		esac;;
	exec-out)
		cmd="$2"
		if [[ "$cmd" == run-as* ]]; then
			dom=int; [ -n "${FAKE_NOTDEBUG:-}" ] && { echo "run-as: package not debuggable: com.aguiluxorojo.fistperon" >&2; exit 1; }
			rest="${cmd#run-as * }"; dir="$FAKE_DATA"
		else
			rest="${cmd#sh -c \'cd * && }"; rest="sh -c '${rest}"
			case "$cmd" in *"/data/"*) dom=extdata; dir="$FAKE_EXT_DATA";; *) dom=extmedia; dir="$FAKE_EXT_MEDIA";; esac
		fi
		if [ "$rest" = "id" ]; then echo "uid=10234(u0_a234) gid=10234"; exit 0; fi
		script="${rest#sh -c \'}"; script="${script%\'}"
		cd "$dir" || exit 1
		case "$script" in
			"stat -c %s . "*) [ -n "${FAKE_NO_CAP:-}" ] && { echo "sha256sum: not found" >&2; exit 127; }; echo CAP_OK; exit 0;;
			"find ."*)
				[ -n "${FAKE_EMPTY:-}" ] && [ "$dom" = int ] && { echo __END_OK; exit 0; }
				[ -n "${FAKE_LIST_ERR:-}" ] && echo "sha256sum: ./files/secret: Permission denied" >&2
				[ -n "${FAKE_LIST_TRUNC:-}" ] && { eval "$script" | head -n 2; exit 0; }
				n=$(cnt "inv_$dom")
				[ -n "${FAKE_MUTATE_ON_INV2:-}" ] && [ "$n" = 2 ] && [ "$dom" = int ] && echo "mutated" >> files/settings.cfg
				eval "$script"; exit 0;;
			"cat \""*)
				p="${script#cat \"}"; p="${p%\"}"; n=$(cnt cat)
				[ -n "${FAKE_RUN_APP_DURING:-}" ] && [ "$n" = "$FAKE_RUN_APP_DURING" ] && touch "$FAKE_CTL/app_started"
				if [ -n "${FAKE_TRUNC_RC:-}" ] && [ "$p" = "$FAKE_TRUNC_RC" ] && [ ! -f "$FAKE_CTL/t1" ]; then head -c 50 "$p"; touch "$FAKE_CTL/t1"; exit 1; fi
				if [ -n "${FAKE_TRUNC_SILENT:-}" ] && [ "$p" = "$FAKE_TRUNC_SILENT" ] && [ ! -f "$FAKE_CTL/t2" ]; then head -c 50 "$p"; touch "$FAKE_CTL/t2"; exit 0; fi
				if [ -n "${FAKE_CORRUPT:-}" ] && [ "$p" = "$FAKE_CORRUPT" ] && [ ! -f "$FAKE_CTL/t3" ]; then flip "$p"; touch "$FAKE_CTL/t3"; exit 0; fi
				if [ -n "${FAKE_MUTATE_AFTER_CAT:-}" ] && [ "$n" = "$FAKE_MUTATE_AFTER_CAT" ]; then cat "$p"; echo "late write" >> "$p"; exit 0; fi
				cat "$p"; exit $?;;
			*) eval "$script";;
		esac;;
esac
