"""Genera la lista de emojis del panel (Keyboard/Resources/emojis.tsv) a partir de la lista
oficial de Unicode, `emoji-test.txt` (https://unicode.org/Public/emoji/latest/emoji-test.txt).

- Solo las formas completas («fully-qualified»), sin el grupo «Component» (tonos y peinados sueltos).
- Categorías y orden como el teclado de Apple: caras y personas juntas, actividades antes que viajes.
- Los tonos de piel van con su emoji base (se eligen manteniéndolo pulsado). De los de dos
  personas solo los de un mismo tono para las dos.
- Cada emoji lleva su versión de Unicode: el teclado esconde los que el iPad aún no sabe dibujar.

Formato de salida, una línea por emoji (tras la línea «@icono» de su categoría):
    emoji<TAB>versión<TAB>tono:versión tono:versión ...

Uso:  python generar_emojis.py ruta/emoji-test.txt
"""
import os
import re
import sys

TONOS = {chr(c) for c in range(0x1F3FB, 0x1F400)}
VS16 = "️"

# grupo de Unicode → pestaña (símbolo SF de la pestaña); en el orden del teclado de Apple
PESTANAS = [
    ("face.smiling", ["Smileys & Emotion", "People & Body"]),
    ("pawprint", ["Animals & Nature"]),
    ("fork.knife", ["Food & Drink"]),
    ("soccerball", ["Activities"]),
    ("car", ["Travel & Places"]),
    ("lightbulb", ["Objects"]),
    ("heart", ["Symbols"]),
    ("flag", ["Flags"]),
]


def main():
    src = sys.argv[1]
    linea = re.compile(r"^([0-9A-F ]+?)\s*;\s*fully-qualified\s*#\s*\S+\s+E(\d+\.\d+)\s")
    grupos = {}
    grupo = None
    for l in open(src, encoding="utf-8"):
        if l.startswith("# group:"):
            grupo = l.split(":", 1)[1].strip()
            grupos.setdefault(grupo, [])
            continue
        m = linea.match(l)
        if not m or grupo is None:
            continue
        e = "".join(chr(int(h, 16)) for h in m.group(1).split())
        grupos[grupo].append((e, m.group(2)))

    def clave(e):
        return "".join(c for c in e if c not in TONOS and c != VS16)

    out = []
    total = variantes = 0
    for icono, gs in PESTANAS:
        out.append("@" + icono)
        for g in gs:
            bases = {}      # clave → [emoji, versión, [(tono, versión)]]
            orden = []
            for e, v in grupos[g]:
                tonos = {c for c in e if c in TONOS}
                k = clave(e)
                if not tonos:
                    if k not in bases:
                        bases[k] = [e, v, []]
                        orden.append(k)
                elif len(tonos) == 1 and k in bases:
                    bases[k][2].append((e, v))
            for k in orden:
                e, v, ts = bases[k]
                out.append(e + "\t" + v + "\t" + " ".join(f"{t}:{tv}" for t, tv in ts))
                total += 1
                variantes += len(ts)
    base = os.path.dirname(os.path.abspath(__file__))
    dst = os.path.join(base, "..", "Keyboard", "Resources", "emojis.tsv")
    with open(dst, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    print(f"{total} emojis, {variantes} con tono de piel -> {os.path.normpath(dst)}")


if __name__ == "__main__":
    main()
