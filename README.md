# Auto Rils

Aplikacija za Mac koja od foldera sa snimcima, slikama, glasom i muzikom slaže rils (1080×1920, 30 sličica u sekundi) kao FilmCraft projekat. Projekat pregledaš, doteraš i izvezeš u FilmCraft-u. Sve radi na tvom računaru. Internet je potreban samo za instalaciju i ažuriranje.

![Gotov rils u programu](docs/tutorijal/6-pregled.png)

## Instalacija

Otvori **Terminal** (Command + razmak, pa ukucaj Terminal), nalepi ovu komandu i pritisni Enter:

```sh
curl -fsSL https://raw.githubusercontent.com/BojanRalic/auto-rils/main/install.sh | zsh
```

Komanda radi sve redom:

1. Preuzima Auto Rils sa ove strane (oko 400 MB, zajedno sa modelima za govor), proverava da je fajl ispravan i stavlja program u folder Applications.
2. Instalira [FilmCraft](https://github.com/storytold/filmcraft) sa njegove zvanične strane, ako ga nemaš.
3. Dodaje u FilmCraft rasporede prozora „Mobilni 9/16“ i „Desktop 16/9“. Prvi je početni. Tvoji rasporedi ostaju. Ako je FilmCraft otvoren, zatvori ga pre komande.
4. Otvara Auto Rils sa tutorijalom.

Potreban je Mac sa Apple čipom (M1 ili noviji) i macOS 13.3 (Ventura) ili noviji.

### Nova verzija

Dole levo u programu klikni **Proveri novu**. Ako postoji novija verzija, klikni **Ažuriraj**. Program se zatvori, zameni i sam ponovo otvori. Rilsovi, profili i podešavanja ostaju. Ažuriranje sa verzije 0.8.0 na noviju preuzima oko 50 MB, jer modeli za govor ostaju na Mac-u. Ista komanda iz Terminala takođe ažurira program.

Program se javlja na internet samo kada tražiš proveru verzije ili preuzimanje. Automatska provera pri pokretanju uključuje se u podešavanjima (Command + zarez).

### Prepoznavanje govora

Mali modeli za srpski i engleski su već u programu i rade bez interneta. Na probnim snimcima mali model za engleski je tačan kao veliki. Za srpski veliki greši nešto manje: oko 13 umesto 16 reči na 100. Veliki model (574 MB) preuzimaš jednim klikom, ispod prepoznatog teksta ili u podešavanjima (Command + zarez). Tu ga i isključuješ ili brišeš.

### Svetla i tamna verzija

Program prati izgled Mac-a. U podešavanjima (Command + zarez) ili u meniju View, pod „Izgled programa“, možeš da izabereš svetlu ili tamnu verziju.

## Tutorijal

**[Kako se pravi rils, korak po korak](TUTORIJAL.md)**, sa slikama.

## Kako se koristi

1. Klikni „Novi rils“ i upiši ime. Program pravi folder sa podfolderima na mestu koje jednom izabereš (na početku `~/Movies/Rilsovi`):

   | Podfolder | Šta ide unutra |
   |---|---|
   | `glas` | snimljen glas (wav, mp3, m4a) |
   | `muzika` | pesma |
   | `kamera` | snimci na kojima neko priča u kameru |
   | `kadrovi` | svi ostali snimci i slike |
   | `logo` | logo, najbolje PNG sa providnom pozadinom |
   | `pre`, `posle` | snimci za šablon „Pre i posle“ |

   Snimci i slike van podfoldera računaju se kao kadrovi.
2. Ubaci fajlove u podfoldere. Program ih sam primeti. Zatim izaberi profil. Postojeći folder možeš i da prevučeš u prozor.
3. Ako ima govora, klikni „Prepoznaj govor“, pročitaj tekst, ispravi ga i iseci poštapalice. Raniji pokušaji iste rečenice već su precrtani.
4. Izaberi ritam (ili šablon) i klikni „Napravi rils“. „Napravi tri verzije“ daje tri različita početka i ritma.
5. Pogledaj brzi pregled. Klik na kadar ga menja drugim, a „Napravi novu verziju“ primenjuje izmene.
6. Klikni „Otvori u FilmCraft-u“ i izvezi.

Uz rils dobijaš tri naslovne slike i nacrt opisa objave. Ako prevučeš folder u kome je više rils foldera, dodaju se svi. „Napravi sve“ ih pravi redom.

Rezultat je u podfolderu `auto-rils`: projekti, `naslovne` i `pregledi`. Fajlovi u `pregledi` su mali i nisu za objavu. Svako pravljenje daje novu verziju (`ime-v1.fcproj`, `ime-v2.fcproj`), a stare ostaju. Originalni snimci se nikad ne menjaju.

### Prostor

Klikni na znak diska gore desno. Prozor „Prostor“ pokazuje sve rilsove, koliko svaki zauzima i koliko je od toga višak: ranije verzije, pregledi i pomoćni fajlovi. Dugme **Obriši…** nudi tri izbora:

- **Obriši samo višak**: ostaje sve što poslednja verzija koristi, pa rils i dalje možeš da menjaš.
- **Ostavi samo video**: za kasniju izmenu rils mora ponovo da se složi iz originalnih snimaka.
- **Obriši sve**: briše ceo rils, zajedno sa videom, projektom i kopijom u folderu `Gotovi videi`.

Kod prva dva izbora ostaju originalni snimci, glas, muzika, tekstovi i poslednji izvezen video. Oni postoje samo kad je rils izvezen u podfolder `auto-rils`. Kod trećeg program nudi da zadrži fajlove koje si sam ubacio u folder rilsa, i to je uključeno dok ne isključiš. Snimci van foldera rilsa se nikad ne diraju. Obrisano ide u Trash, a prostor se oslobodi kad ga isprazniš.

### Imena fajlova pomažu

- `01 plaza.mp4`, `02 most.mp4`: brojevi od 1 do 999 na početku određuju redosled.
- `more.mp4`: kadar se pojavi kada se u govoru pomene more. Padeži se prepoznaju.

### Odvojen mikrofon

Snimak mikrofona stavi u `glas`, a snimak kamere u `kamera`. Program ih sam poravna i koristi zvuk mikrofona. Ako se ne poklapaju, ostaje zvuk kamere i piše upozorenje.

### Izvoz iz FilmCraft-a

Otvori **Export** i klikni plavo dugme **Export**. Početna podešavanja daju 1080×1920, 30 sličica u sekundi i oko 12 Mbps, što odgovara svim mrežama. Preset „Instagram Reels“ ima 8 Mbps i na vodi i sitnoj teksturi ume da pulsira.

## Pravila koja program poštuje

- Tekst, umeci i logo nikad ne ulaze u crvenu zonu: 150 px levo i desno, 210 px gore, 320 px dole.
- Kad se priča u kameru, oči idu u zonu od 617 do 718 px, titl u „space on screen“ (980 do 1122 px), a umeci u donji okvir. Uvećanje je najviše 120 %.
- Kad se ne priča u kameru, titl ide u donji okvir (1157 do 1586 px).
- Glas je uvek glasniji od muzike. Vrh zvuka ne prelazi -1 dB.
- Balans belog je blag, pa zalazak sunca i neon zadržavaju atmosferu.
- Snimci se nikad ne ubrzavaju i ne usporavaju.
- Rils ne može biti duži od 180 s.
- Kad se rečenica ponovi zbog greške, ostaje poslednji pokušaj. Raniji program iseče sam, a „Vrati“ ga vraća.
- Poštapalice i nesigurna ponavljanja program samo predlaže. Seče ih tek kad potvrdiš.
- Kad se čuje govor kog nema u tekstu, program upozori i napiše vreme.

## Za razvoj

- `Sources/AutoRilsCore`: analiza, prepoznavanje govora, plan i slaganje u FilmCraft-u
- `Sources/AutoRilsApp`: prozor (SwiftUI)
- `Sources/auto-rils-cli`: isto to iz terminala, za probe
- `swift test`: testovi
- `tools/build-app.sh`: pravi `build/Auto Rils.app` sa svim pomoćnim programima unutra
- `tools/package.sh`: pakuje aplikaciju za GitHub Release u `dist/`
- `install.sh`: instalacija i ažuriranje, isti skript koristi i sama aplikacija
- `TUTORIJAL.md`: tekst tutorijala, prikazuje ga i aplikacija
- `tools/build-whisper.sh`: prevodi whisper.cpp u samostalan program
- `tools/build-models.sh`: preuzima i sažima modele za govor koji idu u aplikaciju

FilmCraft komande su proverene na verziji 0.20.1, koja je ugrađena u aplikaciju. Pre prelaska na noviju pusti probu na sva tri tipa rilsa. Izvoz je proveren i u FilmCraft-u 0.21.1.

Licence ugrađenih programa su u [tools/LICENSES.txt](tools/LICENSES.txt).
