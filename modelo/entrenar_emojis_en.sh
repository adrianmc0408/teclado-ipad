#!/bin/sh
# Modelo inglés con emojis (como el v7 español): tuits en inglés con emoji → vocabulario con
# emojis → seguir entrenando el modelo inglés con web + tuits. Ver RESUMEN («Inglés con emojis»).
# Necesita datos_en/tuits/*.parquet (4 ficheros de enryu43/twitter100m_tweets).
set -e
cd "$(dirname "$0")"
export TECLADO_IDIOMA=en PYTHONIOENCODING=utf-8
PY=.venv/Scripts/python.exe

$PY preparar_tuits.py --salida tokens_train_tuits.bin

# copias de los tuits para que pesen ~12 % de la mezcla (en español, 9 %)
$PY - <<'EOF'
import os, shutil
d = "datos_en"
web = os.path.getsize(os.path.join(d, "tokens_train.bin"))
t = os.path.getsize(os.path.join(d, "tokens_train_tuits.bin"))
k = max(1, round(0.12 * web / (0.88 * t)))
for i in range(1, k):
    shutil.copy(os.path.join(d, "tokens_train_tuits.bin"), os.path.join(d, f"tokens_train_tuits_{chr(97 + i)}.bin"))
print(f"web {web / 2e6:.0f} M tokens, tuits {t / 2e6:.0f} M x {k} = {k * t / (web + k * t) * 100:.0f} %")
with open(os.path.join(d, "tokens_val_mezcla.bin"), "wb") as f:
    for n in ("tokens_val.bin", "tokens_val_tuits.bin"):
        f.write(open(os.path.join(d, n), "rb").read())
EOF

$PY ampliar_vocab_emojis.py --desde respaldo_en_v1
$PY entrenar.py --seguir --lr 3e-4 --val tokens_val_mezcla.bin --minutos 60
