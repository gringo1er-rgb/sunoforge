# SunoForge

Convertit vos pistes **Suno** (`.m4a`) en **MP3** avec métadonnées complètes et **pochette téléchargée** — en lot, en un glisser-déposer. Versions **macOS** (Swift/AppKit natif, LAME intégré), **Windows** et **Ubuntu** (C#/.NET Avalonia, moteur ffmpeg). **Aucune dépendance à installer.**

![plateformes](https://img.shields.io/badge/plateformes-macOS%20·%20Windows%20·%20Ubuntu-blue) ![licence](https://img.shields.io/badge/licence-MIT-green)

## Télécharger

Depuis la [dernière release](../../releases/latest) :

| Plateforme | Fichier | Installation |
|---|---|---|
| macOS 13+ (universel arm64+x86_64) | `SunoForge.zip` | Dézipper → glisser dans Applications |
| Windows 10/11 x64 | `SunoForge-Windows-x64.zip` | Dézipper → double-cliquer `SunoForge.exe` (SmartScreen : « Plus d'informations → Exécuter quand même ») |
| Ubuntu x86_64 | `suno-forge_1.1-1_amd64.deb` | `sudo apt install ./suno-forge_1.1-1_amd64.deb` (ffmpeg installé automatiquement) |
| Ubuntu portable | `SunoForge-Ubuntu-x86_64.tar.gz` | Détarer → `./SunoForge` (ffmpeg requis) |

Chaque release publie un `SHA256SUMS.txt`.

## Pourquoi

Les exports Suno sont des `.m4a` (Opus dans un conteneur MP4) sans tags ID3 ni image incorporée. macOS sait décoder le MP3 mais **pas l'encoder**, et `afconvert`/`AVAudioFile` ne savent même pas lire l'Opus-dans-MP4 de Suno. SunoForge règle tout :

- décodage via `AVAssetReader` (seul à gérer l'Opus MP4 de Suno) ;
- encodage MP3 via **LAME 3.100 lié statiquement** (CBR 128–320 kbps ou VBR V0/V2) ;
- écriture **ID3v2.3** complète : titre, artiste, album-artist, genre, année, **paroles (USLT)**, style Suno et Track ID (TXXX) ;
- **téléchargement automatique de la pochette** depuis le CDN Suno, incorporée en APIC (JPEG/PNG réel, pas un lien) ;
- traitement **par lots** avec appariement automatique audio ↔ métadonnées ;
- **dossier de sortie au choix**, mémorisé.

## Installation (macOS)

1. Téléchargez `SunoForge.zip` depuis la [dernière release](../../releases/latest) et décompressez-le (double-clic sur le `.zip`).
2. Glissez `SunoForge.app` dans le dossier **Applications**.
3. Premier lancement : l'app n'est pas notarisée par Apple (build communautaire).
   - Faites un **clic-droit (ctrl-clic) → Ouvrir** dans le Finder, puis confirmez ; ou bien
   - si  → **Réglages Système → Confidentialité et sécurité → Sécurité** affiche « SunoForge a été bloqué », cliquez sur **Ouvrir quand même** ([doc Apple](https://support.apple.com/fr-fr/102445)).
   - Cette étape ne se fait **qu'une fois**.

Prérequis pour reconstruire : macOS 13+ avec les Command Line Tools (`xcode-select --install`).

## Utilisation

1. Ouvrez **SunoForge**.
2. **Glissez** vos fichiers `.m4a` **et** les `.txt` de métadonnées Suno dans la fenêtre (les deux boutons font la même chose ; glisser un dossier entier trie automatiquement audio et métadonnées).
3. SunoForge associe chaque musique à sa métadonnée :
   - même nom de base (`chanson.m4a` ↔ `chanson.m4a.txt` ou `chanson.txt`),
   - à défaut, le **Track ID (UUID)** trouvé dans le txt ou dans le nom de fichier,
   - à défaut, le titre.
   Les colonnes *Métadonnée* et *Pochette* affichent ✓ quand tout est prêt.
4. Choisissez le **dossier de sortie**, le débit (320 kbps CBR par défaut), puis **Convertir**.

Sorties nommées `Artiste - Titre.mp3` (décochable). Un `.mp3` fourni en entrée est **recopié sans ré-encodage** (tags remplacés seulement). Formats audio acceptés : m4a (AAC ou Opus), mp3, wav, aac, flac, aiff, caf.

## Format de métadonnées attendu

Le `.txt` d'accompagnement généré par les outils d'export Suno, contenant les sections `--- Track Information ---`, `--- Creation Details ---`, `--- Lyrics ---`, `Cover Art URL:` et le bloc JSON `--- Raw API Response ---`. Les sections texte servent de repli si le JSON est absent.

## Versions Windows et Ubuntu (`crossplatform/`)

Même interface (glisser-déposer, lots, dossier de sortie, débits), moteur différent :
**ffmpeg** (décodage Opus/AAC + encodage libmp3lame) piloté par une app **C#/.NET 8 + Avalonia**,
tags ID3v2.3 écrits par le même algorithme que la version macOS (`Engine/Id3.cs`).

- Windows : le `ffmpeg.exe` est inclus dans le zip, à laisser à côté de `SunoForge.exe`.
- Ubuntu : le `.deb` dépend du paquet `ffmpeg` officiel.
- Les deux binaires sont autonomes (.NET self-contained) : rien d'autre à installer.

Reconstruire :

```bash
cd crossplatform
dotnet publish -c Release -r win-x64    --self-contained true -p:PublishSingleFile=true -o publish/win
dotnet publish -c Release -r linux-x64  --self-contained true -p:PublishSingleFile=true -o publish/linux
```

## Mode ligne de commande (toutes plateformes)

```bash
SunoForge.app/Contents/MacOS/SunoForge --cli \
  --audio piste1.m4a,piste2.m4a \
  --meta piste1.m4a.txt,piste2.m4a.txt \
  --out ~/Music/Suno --bitrate 320   # ou v0 / v2 / 256 / 192 / 128
```

## Reconstruire depuis les sources

```bash
./build.sh            # construit et ouvre SunoForge.app (binaire universel)
INSTALL=1 ./build.sh  # installe aussi dans ~/Applications
```

`build.sh` télécharge LAME 3.100, le compile en statique universel (arm64 + x86_64), compile l'app en tranches séparées puis les fusionne avec `lipo`, assemble le `.app` et le signe ad-hoc.

## Licence

SunoForge : MIT (voir `LICENSE`). LAME 3.100 : LGPL — le script de reconstruction complet est fourni, ce qui satisfait l'obligation de relink.
