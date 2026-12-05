# Licencias: qué se puede vender y qué no

Revisión del 5 dic 2026, pensando en vender la app. **No es asesoramiento legal**: antes de cobrar conviene
que lo mire alguien de propiedad intelectual. Las licencias se han comprobado en las fichas de Hugging Face, en
Zenodo y en la página de OPUS ese día.

## Resumen

| Fuente | Dónde está | Licencia | ¿Uso comercial? |
|---|---|---|---|
| FineWeb-2 español (`HuggingFaceFW/fineweb-2`) | modelo español (todas las versiones), vocabulario | ODC-By 1.0 | ✅ Sí, citando la fuente |
| FineWeb inglés (`HuggingFaceFW/fineweb`, sample-10BT) | modelo inglés v1 (el que va en la app) | ODC-By 1.0 | ✅ Sí, citando la fuente |
| Unicode `emoji-test.txt` y CLDR `annotations/es.xml` | `emojis.tsv`, `emojis_palabras.tsv` | Unicode License v3 | ✅ Sí, incluyendo el aviso de Unicode |
| Nombres de emojis y países del sistema (`toUnicodeName`, `Locale`) | búsqueda de emojis | APIs de Apple | ✅ Sí |
| OpenSubtitles (OPUS, v2024) | modelo español v5, v6 y v7 (el de la app) | **ninguna**; solo pide citar y enlazar opensubtitles.org | ⚠️ Dudoso |
| `pysentimiento/spanish-tweets` | modelo español v7 (emojis, el de la app) | **ninguna** en la ficha | ❌ Riesgo alto |
| `enryu43/twitter100m_tweets` | modelo inglés con emojis (en entrenamiento, no va en la app) | CC BY 4.0 en Zenodo, pero de quien los recopiló, no de los autores de los tuits | ❌ Riesgo alto |
| Código | todo propio, sin paquetes de terceros (`project.yml`) | — | ✅ Sí |

## Lo que está bien

- **FineWeb y FineWeb-2** (ODC-By 1.0): permiten uso comercial si se cita la fuente. El texto de las páginas web
  sigue siendo de sus autores, pero en la UE el entrenamiento entra en la excepción de minería de textos y datos
  (art. 4 de la Directiva 2019/790; en España, art. 67 de la Ley de Propiedad Intelectual), que permite fines
  comerciales salvo que el autor se haya reservado el derecho. FineWeb respeta `robots.txt`.
- **Unicode y CLDR**: licencia permisiva. Basta con incluir su aviso de copyright en los créditos.
- **Código**: no hay librerías de terceros. De Android (LatinIME, Apache 2.0) se tomaron ideas, no código.
  SF Symbols se puede usar dentro de la app, pero no en el icono ni en el logo.

## Los problemas

1. **Tuits** (el modelo español actual y el inglés con emojis). Cada tuit es de quien lo escribió. Los conjuntos
   de datos los recopiló otra gente, y `spanish-tweets` ni siquiera indica licencia. La de Zenodo (CC BY 4.0)
   solo cubre la recopilación: no puede dar permiso sobre textos ajenos. Además, las condiciones de X prohíben
   recopilar contenido sin permiso y usarlo para entrenar modelos, así que es difícil defender que no hay
   reserva de derechos. Encima son datos personales (RGPD), aunque se quitaron las menciones y los enlaces.
2. **Subtítulos** (OpenSubtitles, el modelo español desde la v5). Son transcripciones y traducciones de
   películas y series con derechos de autor, subidas por usuarios a opensubtitles.org. OPUS no da licencia;
   solo pide citar los artículos y enlazar opensubtitles.org. No dice nada de uso comercial.

**Lo que suaviza el riesgo:** la app no lleva ni un trozo de esos textos, solo los pesos de un modelo de
11–23 M parámetros, demasiado pequeño para recitar frases de memoria, y un vocabulario de palabras sueltas (que
no tienen derechos). Que alguien demande a un teclado pequeño es poco probable. Pero poco probable no es lo
mismo que tener permiso: si la app se vende bien, es un punto débil.

## Cómo dejarlo limpio

- **Inglés**: ya lo está. El modelo de la app (`respaldo_en_v1`) es solo FineWeb. Para una versión de pago, el
  modelo inglés con tuits no se debería usar.
- **Español sin emojis**: `respaldo_v4_tildes` es solo FineWeb-2, así que está limpio, pero habla menos como
  en un chat que el v6/v7.
- **Recuperar lo conversacional con datos limpios**, volviendo a ajustar desde el v4:
  - Common Voice, frases en español: **CC0** (dominio público), frases cortas y habladas.
  - Tatoeba: **CC BY 2.0 FR**, frases cotidianas y diálogos cortos; comercial citando la fuente.
  - OpenAssistant (`oasst1`/`oasst2`): **Apache 2.0**, conversaciones; hay poca parte en español.
  - Mensajes sintéticos escritos por un modelo de IA, revisando antes las condiciones de quien lo ofrece.
- **Emojis sin tuits**: hay que buscar otra fuente o generar mensajes sintéticos con emojis. Mientras tanto la
  búsqueda por nombre (Unicode/CLDR) y los emojis por palabra clave siguen funcionando sin el modelo.
- **Créditos en la app**: FineWeb/FineWeb-2 (ODC-By) y el aviso de Unicode. Si al final se quedan los
  subtítulos, también la cita de OPUS y el enlace a opensubtitles.org.
