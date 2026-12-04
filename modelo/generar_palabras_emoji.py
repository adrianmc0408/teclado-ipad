"""Genera qué emoji se sugiere tras cada palabra (Keyboard/Resources/emojis_palabras.tsv) con
las palabras clave oficiales en español de Unicode (CLDR, `common/annotations/es.xml`:
https://github.com/unicode-org/cldr/blob/main/common/annotations/es.xml).

Cada emoji trae palabras clave («🍺: bar | cerveza | jarra | jarra de cerveza») y un nombre
(«jarra de cerveza»). Para cada palabra suelta se queda con el emoji que mejor encaja:

  - nombre igual a la palabra > palabra clave que además está en el nombre > palabra clave;
  - a igualdad, el emoji más usado (lista de los más usados de Unicode) y luego el que va
    antes en el orden de Unicode;
  - si solo es palabra clave (no sale en el nombre), solo con los emojis muy usados;
  - las 400 palabras más frecuentes del idioma, solo con un emoji muy usado;
  - las palabras demasiado genéricas («cara», «mano»: más de 25 emojis y ninguno que se llame
    así) no sugieren nada.

Las palabras van plegadas como en el teclado (minúscula, sin tildes, ñ → n).
Necesita `Keyboard/Resources/emojis.tsv` (generar_emojis.py) para usar la misma forma de
cada emoji que el panel.

Uso:  python generar_palabras_emoji.py ruta/es.xml
"""
import html
import os
import re
import sys
import unicodedata
from collections import defaultdict

VS16 = "️"
TONOS = {chr(c) for c in range(0x1F3FB, 0x1F400)}

# los más usados, de más a menos (frecuencia de emojis publicada por Unicode, 2021)
MAS_USADOS = (
    "😂❤️🤣👍😭🙏😘🥰😍😊🎉😁💕🥺😅🔥☺️🤦♥️🤷🙄😆🤗😉🎂🤔👏🙂😳🥳😎👌💜😔💪✨💖👀😋😏😢👉💗😩💯🌹💞🎈💙"
    "😃😡💐😜🙈🤞😄🤤🙌🤪❣️😀💋💀👇💔😌💓🤩🙃😬😱😴🤭😐🌞😒😇🌸😈🎶✌️🎊🥵😞💚☀️🖤💰😚👑🎁💥🙋☹️😑🥴👈💩✅"
)

NO = {"con", "sin", "por", "para", "del", "las", "los", "una", "uno", "que", "más", "mas", "muy", "otro"}


def plegar(w):
    w = unicodedata.normalize("NFD", w.lower())
    return "".join(c for c in w if unicodedata.category(c) != "Mn")


def clave(e):
    return "".join(c for c in e if c not in TONOS and c != VS16)


def main():
    base = os.path.dirname(os.path.abspath(__file__))
    res = os.path.join(base, "..", "Keyboard", "Resources")
    orden = {}
    for l in open(os.path.join(res, "emojis.tsv"), encoding="utf-8"):
        if l.startswith("@") or not l.strip():
            continue
        e = l.split("\t")[0]
        orden.setdefault(clave(e), (len(orden), e))

    usados = {}
    i = 0
    for e in re.findall(r".️?", MAS_USADOS):
        usados.setdefault(clave(e), i)
        i += 1

    xml = open(sys.argv[1], encoding="utf-8").read()
    claves, nombre = {}, {}
    for cp, tipo, txt in re.findall(r'<annotation cp="([^"]+)"( type="tts")?>([^<]*)</annotation>', xml):
        k = clave(html.unescape(cp))
        if k not in orden:
            continue
        txt = html.unescape(txt)
        if tipo:
            nombre[k] = plegar(txt.strip())
        else:
            claves[k] = [plegar(t.strip()) for t in txt.split("|")]

    cand = defaultdict(list)     # palabra → [(puntuación, emoji)]
    for k, ks in claves.items():
        n = nombre.get(k, "")
        palabras_nombre = set(n.split())
        for w in set(ks) | ({n} if n else set()):
            if " " in w or len(w) < 3 or w in NO or not w.isalpha():
                continue
            p = 1
            if w == n:
                p = 4
            elif w in palabras_nombre:
                p = 2
            cand[w].append((p, k))

    # las 400 palabras más frecuentes («bien», «casa», «día»): solo con un emoji muy usado
    comunes = set()
    for l in open(os.path.join(res, "vocab_es.tsv"), encoding="utf-8"):
        f = l.rstrip("\n").split("\t")
        if len(f) >= 2 and f[0].isdigit() and f[1].isalpha():
            comunes.add(plegar(f[1]))
            if len(comunes) >= 400:
                break

    out = []
    for w, cs in sorted(cand.items()):
        top = max(p for p, _ in cs)
        mejor = min(cs, key=lambda c: (-c[0], usados.get(c[1], 999), orden[c[1]][0]))
        muy_usado = usados.get(mejor[1], 999) < 60
        if len(cs) > 25 and top < 4 or w in comunes and not muy_usado:
            continue
        # solo palabra clave (ni nombre ni parte de él): «bueno» → 🦸, «comida» → 🦐... solo si
        # es de los emojis más usados («gracias» → 🙏)
        if mejor[0] == 1 and usados.get(mejor[1], 999) >= 100:
            continue
        # hasta 3 (la barra los enseña juntos en el último hueco), con las mismas condiciones
        cs = sorted(cs, key=lambda c: (-c[0], usados.get(c[1], 999), orden[c[1]][0]))
        elegidos = [k for p, k in cs
                    if (p >= 2 or usados.get(k, 999) < 100)
                    and (w not in comunes or usados.get(k, 999) < 60)][:3]
        out.append(f"{w}\t" + " ".join(orden[k][1] for k in elegidos))
    dst = os.path.join(res, "emojis_palabras.tsv")
    with open(dst, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    print(f"{len(out)} palabras -> {os.path.normpath(dst)}")


if __name__ == "__main__":
    main()
