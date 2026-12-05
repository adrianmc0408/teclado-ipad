# Teclado Dividido para iPad

Teclado para iPad (pensado para el iPad Pro de 11", que no trae teclado dividido) que imita el de Apple:

- Teclado completo o dividido: separa dos dedos sobre el teclado para dividirlo y júntalos para unirlo.
- Deslizar hacia abajo en una tecla escribe el carácter gris (números y símbolos), como el de iPad.
- Barra espaciadora (o dos dedos) como trackpad para mover el cursor, con aceleración (lento para afinar letra a letra, rápido para cruzar el texto) y multitáctil: mantén un dedo en la barra y desliza con otro.
- Acentos con pulsación larga, mayúsculas automáticas, doble espacio = punto, bloqueo de mayúsculas.
- Autocorrección y sugerencias con un modelo de idioma propio que funciona en el propio iPad: pone las
  tildes, eñes y apóstrofos que faltan (también en la palabra anterior al escribir la siguiente: «que tal» →
  «qué tal») y corrige nombres propios («garcia» → «García»). Borrar justo después deshace la corrección; si
  deshaces la misma dos veces, aprende tu palabra.
- Español e inglés a la vez, sin cambiar de idioma: detecta en cuál escribes por las últimas palabras.
- Zonas de pulsación dinámicas: las teclas probables "crecen" de forma invisible. El teclado aprende cómo
  pulsas (hacia dónde se desvía tu dedo y cuánto) y ajusta la fuerza de las zonas a tu precisión.
- Teclas fantasma en el borde del teclado dividido (como en el de Apple).
- Corrige letras de más, de menos o cambiadas de orden («caasa», «csa» → «casa»).
- Emojis: todos los de Unicode con sus tonos de piel (mantén pulsado), en un panel con el botón 🙂 de
  la barra, y sugeridos: los que sueles poner tú, los que el modelo predice por la frase entera («te quiero
  mucho» → ❤️, «happy birthday» → 🎂 🥳) y los de las palabras clave de Unicode («gracias» → 🙏). Como en el iPhone, los tuyos y
  los de palabras clave solo salen en los campos donde usas emojis (en WhatsApp sí, en Mail no).
  Con «Buscar emoji», arriba del panel, se buscan por nombre («pizza», «bandera españa», «beer») y con la IA
  («cumple» → 🎂 🥳, «finde» → 🍻). Al escribir un país sale su bandera y, en inglés, los emojis por su
  nombre («beer» → 🍺).
- Mantén pulsada una sugerencia para olvidar una palabra que aprendió de ti, o mira y borra todas en la app
  («Palabras aprendidas»).
- Comillas y guiones tipográficos como el de Apple («"» → “ ”, «'» → ’, «--» → —).
- Ajustes en la app: autocorrección, mayúsculas, doble espacio, emojis, sonido y vibración.

## Instalar

Cada push a `main` compila en GitHub Actions y publica la IPA sin firmar en
[Releases](../../releases/latest). Se instala con atvloadly o Sideloadly (cuenta de Apple gratuita).

Después: Ajustes › General › Teclado › Teclados › Añadir teclado › Teclado Dividido, y activar
«Permitir acceso total».

## Modelo de idioma

`modelo/` contiene el entrenamiento (PyTorch, GPU NVIDIA). En Windows: doble clic en `modelo/entrenar.bat`.
Al terminar, copiar `modelo/salida/modelo_es.bin` y `modelo/salida/vocab_es.tsv` a `Keyboard/Resources/`.
Para el inglés, lo mismo con `TECLADO_IDIOMA=en` (sale en `modelo/salida_en/`); el modelo inglés que va en la
app (web, subtítulos y tuits con emojis) se entrena con `modelo/entrenar_en_grande.sh`.

`modelo/simular_toques.py` simula escribir rápido con el dedo desviado y mide cuántas letras acierta el
teclado con y sin zonas dinámicas; `modelo/ajustar_zonas.py` busca con él la mejor fuerza de las zonas.

Estado del proyecto y cómo continuar: [RESUMEN.md](RESUMEN.md)
