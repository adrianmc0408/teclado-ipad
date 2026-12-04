"""Pasa el modelo v6 al vocabulario con emojis (el que deja preparar_tuits.py).

Copia todos los pesos y añade una fila de embedding por emoji: empiezan en la media de las
palabras con algo de ruido y aprenden al entrenar. Deja salida/checkpoint.pt listo para
`entrenar.py --seguir` (sin estado del optimizador, que tenía otro tamaño).

Uso:  python ampliar_vocab_emojis.py [--desde respaldo_v6_movil]
"""
import argparse
import os

import torch

from comun import DATOS, FIRST_WORD_ID, SALIDA, VOCAB

BASE = os.path.dirname(os.path.abspath(__file__))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--desde", default="respaldo_v6_movil")
    args = ap.parse_args()
    st = torch.load(os.path.join(BASE, args.desde, "checkpoint.pt"), map_location="cpu")
    w = st["model"]["tok.weight"]
    n = sum(1 for _ in open(os.path.join(DATOS, VOCAB), encoding="utf-8")) - 1
    extra = n - w.shape[0]
    assert extra > 0, f"el vocabulario ({n}) no es mayor que el del modelo ({w.shape[0]})"
    g = torch.Generator().manual_seed(7)
    palabras = w[FIRST_WORD_ID:].float()
    nuevas = palabras.mean(0, keepdim=True) + 0.5 * palabras.std(0, keepdim=True) * torch.randn(extra, w.shape[1], generator=g)
    st["model"]["tok.weight"] = torch.cat([w, nuevas.to(w.dtype)])
    cfg = dict(st["cfg"])
    cfg["vocab"] = n
    os.makedirs(SALIDA, exist_ok=True)
    torch.save({"model": st["model"], "cfg": cfg}, os.path.join(SALIDA, "checkpoint.pt"))
    print(f"{args.desde}: vocabulario {w.shape[0]} → {n} (+{extra} emojis) en salida/checkpoint.pt")


if __name__ == "__main__":
    main()
