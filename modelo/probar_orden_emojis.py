"""Cómo ordenar los emojis que predice el modelo en la barra (hasta 3, tras un espacio).

Ahora: los 3 más probables que pasan del umbral (0,005). Salen mucho 😂 ❤️ 😍, que van detrás de
todo. Alternativa (la de la búsqueda, probar_busqueda_emojis.py): ordenar por
log p - ALFA · log p(sin contexto), que da los que la frase hace más probables («cervezas» →
🍻 🍺). Mezcla: el primero el más probable y los otros dos por ese orden.

En las posiciones de tuits donde de verdad iba un emoji se mide cuántas veces está entre los
que se enseñan (con el mismo umbral para enseñar algo) y cuántos se enseñan de media.

Uso:  python probar_orden_emojis.py [--modelo salida] [--n 300]
"""
import argparse
import os
import sys

import numpy as np
import torch

from comun import DATOS, EOS, IDIOMA, VOCAB, read_vocab
from entrenar import TecladoLM

BASE = os.path.dirname(os.path.abspath(__file__))
UMBRAL = 0.005


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    ap = argparse.ArgumentParser()
    ap.add_argument("--modelo", default="salida")
    ap.add_argument("--n", type=int, default=300, help="lotes de 64 trozos")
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

    prior = probs(torch.tensor([[EOS]]).cuda())[0, -1, e0:]
    lprior = torch.log(prior + 1e-12)

    # variantes: (nombre, alfa, cuántos por probabilidad pura, suelo de probabilidad para el resto)
    variantes = [("ahora: 3 más probables", 0.0, 3, UMBRAL)]
    for a in (0.3, 0.5):
        for suelo in (UMBRAL, 0.002, 0.001):
            variantes.append((f"1 probable + 2 por alfa {a}, suelo {suelo}", a, 1, suelo))
    variantes.append(("3 por alfa 0.5, suelo 0.002", 0.5, 0, 0.002))
    acierto = np.zeros(len(variantes)); ensenados = np.zeros(len(variantes))
    emo_pos = 0
    rng = np.random.default_rng(5)
    d = np.memmap(os.path.join(DATOS, "tokens_val_tuits.bin"), dtype=np.uint16, mode="r")
    for _ in range(args.n):
        ix = rng.integers(0, len(d) - ctx - 1, 64)
        x = torch.from_numpy(np.stack([d[i:i + ctx] for i in ix]).astype(np.int64)).cuda()
        y = torch.from_numpy(np.stack([d[i + 1:i + 1 + ctx] for i in ix]).astype(np.int64)).cuda()
        p = probs(x)[..., e0:]
        es = y >= e0
        pe = p[es]                      # [N, E] solo donde iba un emoji
        ye = (y[es] - e0)
        emo_pos += len(ye)
        hay = pe.max(-1).values >= UMBRAL
        lp = torch.log(pe + 1e-12)
        for k, (_, a, npuro, suelo) in enumerate(variantes):
            puro = pe.topk(3, -1).indices
            s = lp - a * lprior
            s = torch.where(pe >= suelo, s, torch.full_like(s, -1e9))
            if npuro:
                s.scatter_(1, puro[:, :npuro], -1e9)
            otros = s.topk(3 - npuro, -1)
            elegidos = torch.cat([puro[:, :npuro], otros.indices], 1)
            valido = torch.cat([pe.gather(1, puro[:, :npuro]) >= UMBRAL, otros.values > -1e8], 1)
            valido &= hay[:, None]
            acierto[k] += ((elegidos == ye[:, None]) & valido).any(-1).sum().item()
            ensenados[k] += valido.sum().item()
    print(f"{emo_pos} posiciones de tuits donde iba un emoji\n")
    for k, (nombre, *_r) in enumerate(variantes):
        print(f"  {nombre:42} acierta {acierto[k] / emo_pos * 100:5.1f} %   enseña {ensenados[k] / emo_pos:.2f} de media")

    stoi = {w: i for i, w in enumerate(words)}
    from comun import NUM, UNK, tokenize
    print("\nFrases (ahora | 1 probable + 2 por alfa 0.5, suelo 0.002):")
    frases_en = ["let's grab some beers", "happy birthday", "going to the beach", "i miss you so much",
                 "game day", "it's so cold", "going to bed", "i love you so much", "i feel sick",
                 "finally friday", "passed my exam", "this rain is disgusting"]
    for f in frases_en if IDIOMA == "en" else ["vamos a tomar unas cervezas", "feliz cumpleaños", "nos vamos a la playa", "qué ganas de verte",
              "hoy juega el madrid", "qué frío hace", "me voy a dormir", "te quiero mucho", "estoy malo",
              "por fin viernes", "examen aprobado", "qué asco de lluvia"]:
        ids = [EOS] + [NUM if n == "<num>" else stoi.get(n, UNK) for n, _, _ in tokenize(f, emojis=True)]
        pe = probs(torch.tensor([ids[-ctx:]]).cuda())[0, -1, e0:]
        ahora = [i for i in pe.topk(3).indices.tolist() if pe[i] >= UMBRAL]
        if not ahora:
            print(f"  {f:30} (nada)")
            continue
        s = torch.log(pe + 1e-12) - 0.5 * lprior
        s[pe < 0.002] = -1e9
        s[ahora[0]] = -1e9
        otros = [i for i in s.topk(2).indices.tolist() if s[i] > -1e8]
        nueva = [ahora[0]] + otros
        print(f"  {f:30} {' '.join(display[i + e0] for i in ahora):12} | {' '.join(display[i + e0] for i in nueva)}")


if __name__ == "__main__":
    main()
