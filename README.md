# Teclado Dividido para iPad

Teclado para iPad (pensado para el iPad Pro de 11", que no trae teclado dividido) que imita el de Apple:

- Teclado completo o dividido: separa dos dedos sobre el teclado para dividirlo y júntalos para unirlo.
- Deslizar hacia abajo en una tecla escribe el carácter gris (números y símbolos), como el de iPad.
- Barra espaciadora (o dos dedos) como trackpad para mover el cursor.
- Acentos con pulsación larga, mayúsculas automáticas, doble espacio = punto, bloqueo de mayúsculas.
- Autocorrección y sugerencias con un modelo de idioma propio (español de España) que funciona en el iPad.
- Zonas de pulsación dinámicas: las teclas probables "crecen" de forma invisible y el teclado aprende cómo pulsas.
- Teclas fantasma en el borde del teclado dividido (como en el de Apple).
- Botón para pegar el portapapeles.

## Instalar

Cada push a `main` compila en GitHub Actions y publica la IPA sin firmar en
[Releases](../../releases/latest). Se instala con atvloadly o Sideloadly (cuenta de Apple gratuita).

Después: Ajustes › General › Teclado › Teclados › Añadir teclado › Teclado Dividido, y activar
«Permitir acceso total».

## Modelo de idioma

`modelo/` contiene el entrenamiento (PyTorch, GPU NVIDIA). En Windows: doble clic en `modelo/entrenar.bat`.
Al terminar, copiar `modelo/salida/modelo_es.bin` y `modelo/salida/vocab_es.tsv` a `Keyboard/Resources/`.

Estado del proyecto y cómo continuar: [RESUMEN.md](RESUMEN.md)
