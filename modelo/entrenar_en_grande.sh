#!/bin/sh
# Inglés grande (384×6, como el español v3+) desde cero con web + subtítulos + tuits con emojis.
# Necesita datos_en/subtitulos/en_actual.txt (TECLADO_IDIOMA=en python bajar_subtitulos.py --max-mb 900)
# y los tuits ya preparados (entrenar_emojis_en.sh). Ver RESUMEN («Inglés grande»).
set -e
cd "$(dirname "$0")"
export TECLADO_IDIOMA=en PYTHONIOENCODING=utf-8
PY=.venv/Scripts/python.exe
FIN=${FIN:-05:20}   # hora a la que debe acabar la fase principal (luego 12 min de cierre)

# subtítulos → tokens_train_sub.bin y tokens_val_charla.bin
$PY preparar_subtitulos.py --salida tokens_train_sub.bin

# la mitad de los subtítulos, «escrita en el móvil» (menos comas y puntos finales), para que
# en total pesen como la web (como en el español: una copia normal y otra de móvil)
$PY - <<'EOF'
import numpy as np, os
from comun import EOS
d = "datos_en"
t = np.fromfile(os.path.join(d, "tokens_train_sub.bin"), dtype=np.uint16)
mid = len(t) // 2
mid = mid + int(np.argmax(t[mid:] == EOS)) + 1        # corta tras un fin de mensaje
t[:mid].tofile(os.path.join(d, "tokens_train_sub.bin"))
t[mid:].tofile(os.path.join(d, "tokens_sub_mitad.bin"))
print(f"subtítulos: {mid / 1e6:.0f} M normales + {(len(t) - mid) / 1e6:.0f} M para la versión de móvil")
EOF
$PY preparar_movil.py --entrada tokens_sub_mitad.bin --salida tokens_train_sub_b.bin
rm -f datos_en/tokens_sub_mitad.bin

# validación: web + conversación + tuits
cat datos_en/tokens_val.bin datos_en/tokens_val_charla.bin datos_en/tokens_val_tuits.bin > datos_en/tokens_val_todo.bin

MIN=$(( ($(date -d "$FIN" +%s) - $(date +%s)) / 60 - 2 ))
echo "Entrenando $MIN minutos (hasta las $FIN)"
$PY entrenar.py --dim 384 --capas 6 --cabezas 6 --batch 256 --lr 1e-3 --minutos "$MIN" --val tokens_val_todo.bin
# cierre con lr bajo (en el español fue lo que más ayudó al final)
$PY entrenar.py --seguir --dim 384 --capas 6 --cabezas 6 --batch 256 --lr 2e-4 --minutos 12 --val tokens_val_todo.bin
