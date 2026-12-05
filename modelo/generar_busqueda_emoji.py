"""Genera el índice de búsqueda de emojis (Keyboard/Resources/emojis_buscar.tsv) con los nombres y
palabras clave oficiales de Unicode en español y en inglés (CLDR, `common/annotations/es.xml` y
`en.xml`: https://github.com/unicode-org/cldr/tree/main/common/annotations).

Además de las de CLDR, cada emoji lleva las palabras de su grupo («animal» en todos los animales,
«comida», «bebida», «deporte», «transporte»...): CLDR solo pone «animal» en 3 emojis, y buscar
«animal» debe sacar todos, como en el teclado de Apple. Los grupos salen de tramos del orden del
panel (`emojis.tsv`, que sigue el de Unicode).

Formato, una línea por emoji (sin tono ni FE0F, como `Emojis.Item.base`), palabras plegadas
(minúscula, sin tildes) y separadas por espacios:
    emoji<TAB>nombre es<TAB>claves es<TAB>nombre en<TAB>claves en<TAB>puesto entre los más usados

Uso:  python generar_busqueda_emoji.py ruta/es.xml ruta/en.xml
"""
import html
import os
import re
import sys
import unicodedata

from generar_palabras_emoji import MAS_USADOS, clave, plegar

VACIAS = {"de", "del", "la", "las", "el", "los", "y", "e", "o", "con", "en", "a", "al", "un", "una", "para",
          "por", "sin", "que", "se", "su", "of", "the", "an", "and", "with", "in", "on", "for", "to", "or",
          "at", "as", "by"}

# tramos del panel (primero y último, ambos incluidos) → palabras en español y en inglés
GRUPOS = [
    ("🐵", "🦠", "animal animales", "animal animals"),
    ("🐵", "🦡", "mamifero", "mammal"),
    ("🦃", "🐦‍🔥", "ave pajaro", "bird"),
    ("🐸", "🦖", "reptil", "reptile"),
    ("🐳", "🦪", "mar marino", "sea ocean marine"),
    ("🐌", "🦠", "bicho insecto", "bug insect"),
    ("💐", "🪾", "planta naturaleza", "plant nature"),
    ("🍇", "🥥", "fruta", "fruit"),
    ("🥑", "🫜", "verdura hortaliza vegetal", "vegetable veggie"),
    ("🍇", "🥡", "comida", "food"),
    ("🍦", "🍯", "dulce postre", "sweet dessert"),
    ("🍼", "🧊", "bebida", "drink beverage"),
    ("🎃", "🎁", "fiesta celebracion", "party celebration"),
    ("🏆", "🥉", "premio", "award prize"),
    ("⚽", "🥌", "deporte", "sport"),
    ("🎯", "🪆", "juego", "game"),
    ("🌍", "🎪", "lugar sitio", "place"),
    ("🚂", "🛼", "transporte vehiculo", "transport vehicle"),
    ("⚓", "🛸", "transporte viaje", "transport travel"),
    ("🕛", "🕦", "hora reloj", "clock time"),
    ("🌑", "🌊", "tiempo clima cielo", "weather sky"),
    ("👓", "💎", "ropa moda", "clothes clothing fashion"),
    ("🎼", "🪉", "musica", "music"),
    ("🪙", "💹", "dinero", "money"),
    ("💘", "🤍", "corazon amor", "heart love"),
    ("👋", "🙏", "mano gesto", "hand gesture"),
    ("🧑‍⚕️", "👩‍🚒", "trabajo profesion oficio", "job profession work"),
    ("😀", "😾", "cara", "face"),
]

# palabras de chat que CLDR no tiene («jaja», «cumple», «finde»), en español
EXTRA = {
    "jaja jajaja jeje xd": "😂🤣😆😹😅😁",
    "cumple cumpleanos felicidades": "🎂🥳🎉🎁🎈🍰🧁🎊",
    "playa verano": "🏖️🌊🏝️⛱️☀️🐚🩴🌴👙🕶️😎",
    "finde": "🥳🍻🎉😎🙌🤙",
    "noche dormir sueño": "😴🌙💤🛌🌃",
    "gracias": "🙏😊🤗❤️",
    "vale ok": "👍👌🆗",
    "fiesta": "🥳🎉🍾🪩💃🕺",
    "guapo guapa": "😍🔥😎🥰",
    "asco": "🤢🤮😖",
    "miedo": "😱😨😰👻",
    "beso besos": "😘💋😚😙",
    "abrazo": "🤗🫂",
}

def palabras(s):
    return [w for w in re.split(r"[^\w]+", plegar(s)) if w and w not in VACIAS]


def leer(ruta):
    """{emoji sin tono ni FE0F: (palabras del nombre, palabras clave)}"""
    nombres, claves = {}, {}
    for m in re.finditer(r'<annotation cp="([^"]+)"( type="tts")?>([^<]*)</annotation>', open(ruta, encoding="utf-8").read()):
        e, tts, txt = clave(html.unescape(m.group(1))), m.group(2), html.unescape(m.group(3))
        if tts:
            nombres[e] = palabras(txt)
        else:
            claves[e] = [w for k in txt.split("|") for w in palabras(k)]
    return nombres, claves


def unicos(ws, quitar=()):
    out = []
    for w in ws:
        if w not in out and w not in quitar:
            out.append(w)
    return out


def main():
    base = os.path.dirname(os.path.abspath(__file__))
    res = os.path.join(base, "..", "Keyboard", "Resources")
    orden = []
    for l in open(os.path.join(res, "emojis.tsv"), encoding="utf-8"):
        if l.startswith("@") or not l.strip():
            continue
        orden.append(clave(l.split("\t")[0]))
    pos = {e: i for i, e in enumerate(orden)}
    grupo_es = {e: [] for e in orden}
    grupo_en = {e: [] for e in orden}
    for ws, es_ in EXTRA.items():
        for e in re.findall(r".[️]?", es_):
            grupo_es[clave(e)] += [plegar(w) for w in ws.split()]
    for a, b, es, en in GRUPOS:
        ia, ib = pos[clave(a)], pos[clave(b)]
        for e in orden[ia:ib + 1]:
            grupo_es[e] += es.split()
            grupo_en[e] += en.split()
    es_n, es_k = leer(sys.argv[1])
    en_n, en_k = leer(sys.argv[2])
    usados = {}
    for e in re.findall(r".[️]?", MAS_USADOS):
        usados.setdefault(clave(e), len(usados) + 1)
    faltan = 0
    with open(os.path.join(res, "emojis_buscar.tsv"), "w", encoding="utf-8", newline="\n") as f:
        for e in orden:
            if e not in es_n and e not in en_n:
                faltan += 1
            ne = unicos(es_n.get(e, []))
            ke = unicos(es_k.get(e, []) + grupo_es[e], ne)
            ni = unicos(en_n.get(e, []))
            ki = unicos(en_k.get(e, []) + grupo_en[e], ni)
            f.write("\t".join([e, " ".join(ne), " ".join(ke), " ".join(ni), " ".join(ki), str(usados.get(e, ""))]) + "\n")
    print(f"{len(orden)} emojis; {faltan} sin nombre en CLDR (los compone el iPad: ZWJ y banderas)")


if __name__ == "__main__":
    main()
