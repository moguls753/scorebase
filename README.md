# ScoreBase

[ScoreBase](https://scorebase.org) is an open-source search engine for sheet music. It brings free scores and commercial editions together in one catalogue.

Search by title or composer, then narrow the results by instrument, voicing, genre, period or difficulty. Edition details help distinguish a full score from a set of parts or an individual part.

## How search works

**[Catalogue search](https://scorebase.org)** covers the full catalogue. Rails and SQLite FTS5 handle keyword search and filters. ScoreBase normalizes names and instrumentation across sources so that different spellings and labels are easier to find.

**[Smart Search](https://scorebase.org/smart-search)** covers a subset of the catalogue. It accepts questions such as “What can two clarinets and a piano play at an intermediate level?” The Python service uses mLateOn to match the question against edition descriptions. A language model then selects up to three works from the candidates.

Where MusicXML is available, ScoreBase uses music21 to extract features such as pitch ranges, rhythm and duration. Difficulty estimates are a guide, not a guarantee of playability.

## Catalogue sources

| Source | Repertoire |
| --- | --- |
| [PDMX](https://github.com/pnlong/PDMX) | Community-contributed scores |
| [CPDL](https://www.cpdl.org) | Choral music |
| [IMSLP](https://imslp.org) | Classical repertoire |
| [OpenScore](https://openscore.cc) | Lieder and string quartets |
| Sheet Music Direct and Stretta Music | Commercial editions |

## Explore the code

- [Rails catalogue and importers](app/services/)
- [MusicXML analysis](rag/extract.py)
- [Semantic retrieval](rag/src/pipeline/mlateon.py) and [recommendation selection](rag/src/llm/result_selector.py)
- [Prometheus and Grafana metrics](observability/)

Found a bug or an incorrectly described edition? [Open an issue](https://github.com/moguls753/scorebase/issues) with a link to the page and what you expected to find.

## License and attribution

The [GNU AGPL v3.0](LICENSE) covers the ScoreBase software. Sheet music and catalogue data have their own terms. Sources include PDMX (CC BY 4.0) and OpenScore (CC0). Check the source of each edition for its license.
