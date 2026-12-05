"""Búsqueda de emojis con el modelo: qué emojis salen al buscar una palabra («pizza», «cumple»).

El modelo no sabe nombres de emojis, pero sí qué emoji suele ir detrás de cada frase (lo
aprendió de tuits). Para buscar se le da lo buscado como frase y se miran los emojis más
probables detrás. Solo con la probabilidad salen casi siempre los mismos (😂 ❤️ 😍 van
detrás de todo), así que se divide por lo probable que es cada emoji sin contexto, elevado a
`ALFA`: se queda con los que la búsqueda hace más probables. Aquí se comparan varios ALFA.

Uso:  python probar_busqueda_emojis.py [--modelo salida]
"""
import argparse
import os
import sys

import torch

from comun import DATOS, EOS, IDIOMA, NUM, UNK, VOCAB, read_vocab, tokenize
from entrenar import TecladoLM

BASE = os.path.dirname(os.path.abspath(__file__))
BUSQUEDAS = ["pizza", "cumple", "finde", "resaca", "ánimo", "playa", "gato", "perro", "amor", "fútbol",
             "dinero", "fiesta", "triste", "enfadado", "frío", "calor", "lluvia", "sol", "café", "cerveza",
             "música", "examen", "dormir", "comida", "navidad", "corazón", "risa", "fuego", "ok", "gracias",
             "beso", "madrid", "españa", "coche", "avión", "flor", "verde", "rojo", "muerto", "asco"]
ALFAS = (0.0, 0.5, 0.8, 1.0)


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser()
    ap.add_argument("--modelo", default="salida")
    args = ap.parse_args()
    st = torch.load(os.path.join(BASE, args.modelo, "checkpoint.pt"), map_location="cuda")
    c = st["cfg"]
    model = TecladoLM(c["vocab"], c["dim"], c["layers"], c["heads"], c["ctx"]).cuda()
    model.load_state_dict(st["model"])
    model.eval()
    words, display, _ = read_vocab(os.path.join(DATOS, VOCAB))
    e0 = next(i for i in range(c["first_word_id"], len(words)) if not words[i][0].isalpha())
    stoi = {w: i for i, w in enumerate(words)}

    @torch.no_grad()
    def emo(ids):
        with torch.autocast("cuda", dtype=torch.bfloat16):
            p = torch.softmax(model(torch.tensor([ids]).cuda()).float(), -1)[0, -1]
        return p[e0:]

    if IDIOMA == "en":
        BUSQUEDAS[:] = ["pizza", "birthday", "weekend", "hangover", "beach", "cat", "dog", "love", "football",
                        "money", "party", "sad", "angry", "cold", "hot", "rain", "sun", "coffee", "beer",
                        "music", "exam", "sleep", "food", "christmas", "heart", "fire", "thanks", "kiss"]
    base = emo([EOS])
    for a in ALFAS:
        print(f"\nALFA {a}:")
        for q in BUSQUEDAS:
            ids = [EOS] + [NUM if n == "<num>" else stoi.get(n, UNK) for n, _, _ in tokenize(q, emojis=True)]
            p = emo(ids)
            s = torch.log(p + 1e-12) - a * torch.log(base + 1e-12)
            top = s.topk(8).indices.tolist()
            print(f"  {q:10} " + " ".join(display[i + e0] for i in top))


if __name__ == "__main__":
    main()
