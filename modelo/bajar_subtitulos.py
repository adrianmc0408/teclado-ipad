"""Baja subtítulos en español de películas y series recientes (OpenSubtitles 2024, de OPUS).

El zip de OPUS (10 GB) va ordenado por año y título: se lee solo su índice (64 MB) y se bajan
con peticiones por rangos únicamente los ficheros que interesan, una versión por título (la
más larga). Por defecto 2012–2023: unos 16.800 títulos, ~700 MB.

Uso:  python bajar_subtitulos.py [--desde 2012] [--hasta 2023] [--hilos 16]
Deja datos/subtitulos/es_actual.txt (una frase por línea). Después:
      python preparar_subtitulos.py --entrada datos/subtitulos/es_actual.txt
"""
import argparse
import io
import os
import re
import struct
import urllib.request
import zipfile
import zlib
from concurrent.futures import ThreadPoolExecutor

from comun import DATOS, IDIOMA

# en inglés (TECLADO_IDIOMA=en) el zip de en, y la salida en datos_en/subtitulos/en_actual.txt
URL = f"https://object.pouta.csc.fi/OPUS-OpenSubtitles/v2024/raw/{IDIOMA}.zip"


class Remoto(io.RawIOBase):
    """Fichero remoto de solo lectura con peticiones por rangos (para leer el índice del zip)."""

    def __init__(self, url):
        self.url, self.pos = url, 0
        r = urllib.request.urlopen(urllib.request.Request(url, method="HEAD"))
        self.size = int(r.headers["Content-Length"])

    def seekable(self): return True
    def readable(self): return True
    def tell(self): return self.pos

    def seek(self, off, whence=0):
        self.pos = off if whence == 0 else self.pos + off if whence == 1 else self.size + off
        return self.pos

    def read(self, n=-1):
        if n is None or n < 0:
            n = self.size - self.pos
        if n == 0 or self.pos >= self.size:
            return b""
        d = rango(self.pos, min(self.pos + n, self.size) - 1)
        self.pos += len(d)
        return d


def rango(a, b):
    req = urllib.request.Request(URL, headers={"Range": f"bytes={a}-{b}"})
    for intento in range(4):
        try:
            return urllib.request.urlopen(req, timeout=60).read()
        except Exception:
            if intento == 3:
                raise


ETIQUETA = re.compile(r"<[^>]+>")


def texto(xml):
    """Frases de un subtítulo en formato raw de OPUS: cada <s> es una frase."""
    out = []
    for s in re.findall(r"<s\b[^>]*>(.*?)</s>", xml, flags=re.S):
        t = " ".join(ETIQUETA.sub(" ", s).split())
        t = t.replace("&quot;", '"').replace("&apos;", "'").replace("&lt;", "<").replace("&gt;", ">").replace("&amp;", "&")
        if t:
            out.append(t)
    return out


def baja(info):
    off, size = info.header_offset, info.compress_size
    d = rango(off, off + 30 + 400 + size)
    metodo = struct.unpack("<H", d[8:10])[0]
    n_nom, n_extra = struct.unpack("<HH", d[26:30])
    datos = d[30 + n_nom + n_extra:30 + n_nom + n_extra + size]
    raw = zlib.decompress(datos, -15) if metodo == 8 else datos
    return texto(raw.decode("utf-8", errors="replace"))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--desde", type=int, default=2012)
    ap.add_argument("--hasta", type=int, default=2023)
    ap.add_argument("--hilos", type=int, default=16)
    ap.add_argument("--max-mb", type=float, default=0, help="si pasa de esto, uno de cada k títulos")
    args = ap.parse_args()
    print("Leyendo el índice del zip...", flush=True)
    z = zipfile.ZipFile(Remoto(URL))
    mejor = {}
    for i in z.infolist():
        m = re.match(rf"OpenSubtitles/raw/{IDIOMA}/(\d{{4}})/(\d+)/[^/]+\.xml$", i.filename)
        if m and args.desde <= int(m.group(1)) <= args.hasta:
            k = (m.group(1), m.group(2))
            if k not in mejor or i.compress_size > mejor[k].compress_size:
                mejor[k] = i
    elegidos = [mejor[k] for k in sorted(mejor)]
    total = sum(i.compress_size for i in elegidos)
    if args.max_mb and total > args.max_mb * 1e6:
        paso = total / (args.max_mb * 1e6)
        elegidos = [e for n, e in enumerate(elegidos) if int(n / paso) != int((n - 1) / paso) or n == 0]
    total = sum(i.compress_size for i in elegidos)
    print(f"{len(elegidos)} títulos de {args.desde} a {args.hasta}, {total / 1e6:.0f} MB", flush=True)
    salida = os.path.join(DATOS, "subtitulos", f"{IDIOMA}_actual.txt")
    os.makedirs(os.path.dirname(salida), exist_ok=True)
    hecho = lineas = 0
    with open(salida + ".tmp", "w", encoding="utf-8") as f, ThreadPoolExecutor(args.hilos) as ex:
        for frases in ex.map(baja, elegidos):
            f.write("\n".join(frases) + "\n")
            hecho += 1
            lineas += len(frases)
            if hecho % 500 == 0:
                print(f"  {hecho}/{len(elegidos)} títulos, {lineas / 1e6:.1f} M frases", flush=True)
    os.replace(salida + ".tmp", salida)
    print(f"Hecho: {hecho} títulos, {lineas / 1e6:.1f} M frases en {salida}")


if __name__ == "__main__":
    main()
