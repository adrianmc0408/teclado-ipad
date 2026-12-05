"""Cómo sugiere emojis el modelo (el que tiene emojis en el vocabulario).

En el teclado, tras un espacio, se enseña el emoji más probable como palabra siguiente si su
probabilidad pasa de un umbral (en el hueco de la sugerencia menos probable). Aquí se mide,
para varios umbrales:

  - en tuits (tokens_val_tuits.bin), donde de verdad iba un emoji: cuántas veces el que se
    enseña es justo ese;
  - en todas las posiciones de tuits y de chat sin emojis (tokens_val_movil.bin): cuántas
    veces se enseñaría alguno (ocupa un hueco de palabra).

Y unas frases de ejemplo.

Uso:  python probar_emojis.py [--modelo salida] [--n 400]
"""
import argparse
import os
import sys

import numpy as np
import torch

from comun import DATOS, EOS, IDIOMA, NUM, UNK, VOCAB, read_vocab, tokenize
from entrenar import TecladoLM

BASE = os.path.dirname(os.path.abspath(__file__))
UMBRALES = (0.02, 0.05, 0.1, 0.2)
FRASES_EN = ["i miss you so much", "happy birthday", "hahaha", "i love you", "i have an exam tomorrow",
             "going to the beach", "thank you so much", "good night", "that's disgusting", "i'm dying of laughter",
             "game day", "let's grab some beers", "i'm so tired", "congratulations", "how are you", "see you tomorrow"]
FRASES = ["qué ganas de verte", "feliz cumpleaños", "jajajaja", "te quiero mucho", "mañana tengo examen",
          "nos vamos a la playa", "muchas gracias", "buenas noches", "qué asco", "me muero de risa",
          "hoy juega el madrid", "vamos a tomar unas cervezas", "estoy muy cansado", "enhorabuena",
          "hola que tal", "nos vemos mañana"]


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser()
    ap.add_argument("--modelo", default="salida")
    ap.add_argument("--n", type=int, default=400, help="lotes de 64 frases")
    args = ap.parse_args()
    st = torch.load(os.path.join(BASE, args.modelo, "checkpoint.pt"), map_location="cuda")
    c = st["cfg"]
    model = TecladoLM(c["vocab"], c["dim"], c["layers"], c["heads"], c["ctx"]).cuda()
    model.load_state_dict(st["model"])
    model.eval()
    words, display, _ = read_vocab(os.path.join(DATOS, VOCAB))
    e0 = next(i for i in range(c["first_word_id"], len(words)) if not words[i][0].isalpha())
    ctx = c["ctx"]

    @torch.no_grad()
    def probs(x):
        with torch.autocast("cuda", dtype=torch.bfloat16):
            return torch.softmax(model(x).float(), -1)

    rng = np.random.default_rng(3)
    sin_emojis = "tokens_val_movil.bin" if IDIOMA == "es" else "tokens_val.bin"
    for nombre in ("tokens_val_tuits.bin", sin_emojis):
        d = np.memmap(os.path.join(DATOS, nombre), dtype=np.uint16, mode="r")
        hay = np.zeros(len(UMBRALES)); acierta = np.zeros(len(UMBRALES))
        emo_pos = top1 = top3 = 0
        tot = 0
        for _ in range(args.n):
            ix = rng.integers(0, len(d) - ctx - 1, 64)
            x = torch.from_numpy(np.stack([d[i:i + ctx] for i in ix]).astype(np.int64)).cuda()
            y = torch.from_numpy(np.stack([d[i + 1:i + 1 + ctx] for i in ix]).astype(np.int64)).cuda()
            p = probs(x)[..., e0:]                      # solo emojis
            best_p, best = p.max(-1)
            best = best + e0
            tot += y.numel()
            es_emoji = y >= e0
            emo_pos += es_emoji.sum().item()
            top1 += (best == y)[es_emoji].sum().item()
            t3 = p.topk(3, -1).indices + e0
            top3 += (t3 == y[..., None]).any(-1)[es_emoji].sum().item()
            for k, u in enumerate(UMBRALES):
                ensena = best_p >= u
                hay[k] += ensena.sum().item()
                acierta[k] += (ensena & (best == y) & es_emoji).sum().item()
        print(f"\n{nombre}: {tot} posiciones, {emo_pos} con emoji ({emo_pos / tot * 100:.1f} %)")
        if emo_pos:
            print(f"  donde iba un emoji: el más probable es ese el {top1 / emo_pos * 100:.1f} %, "
                  f"entre los 3 más probables el {top3 / emo_pos * 100:.1f} %")
        for k, u in enumerate(UMBRALES):
            linea = f"  umbral {u:4.2f}: se enseña emoji en el {hay[k] / tot * 100:5.1f} % de las posiciones"
            if emo_pos:
                linea += f"; donde iba uno, acierta el {acierta[k] / emo_pos * 100:5.1f} %"
            print(linea)

    stoi = {w: i for i, w in enumerate(words)}
    print("\nFrases (los 3 emojis más probables tras la frase):")
    for f in (FRASES if IDIOMA == "es" else FRASES_EN):
        ids = [EOS] + [NUM if n == "<num>" else stoi.get(n, UNK) for n, _, _ in tokenize(f, emojis=True)]
        p = probs(torch.tensor([ids[-ctx:]]).cuda())[0, -1]
        pe = p[e0:]
        top = pe.topk(3)
        txt = "  ".join(f"{display[i + e0]} {v * 100:.1f}%" for v, i in zip(top.values.tolist(), top.indices.tolist()))
        print(f"  {f:32} {txt}   (emoji en total {pe.sum().item() * 100:.0f} %)")


if __name__ == "__main__":
    main()
