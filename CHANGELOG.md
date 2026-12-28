# Changelog

## [0.12.0] - 2026-12-28
- U prozoru „Prostor“ postoji i treći izbor: „Obriši sve“. Briše ceo rils: višak, poslednji video, projekat, isečene kadrove, glas, muziku, tekstove i kopiju u folderu „Gotovi videi“.
- Ako su u folderu rilsa fajlovi koje si sam ubacio, program to kaže i nudi „Zadrži fajlove koje si sam ubacio“. Uključeno je dok ga ne isključiš.
- Snimci van foldera rilsa se nikad ne diraju. Obrisano ide u Trash, a ako brisanje ne uspe, sve se vraća na svoje mesto.
- „Obriši sve“ radi i za rils koji nije izvezen.

## [0.11.0] - 2026-12-28
- Nov prozor „Prostor“: svi rilsovi na jednom mestu, koliko svaki zauzima i koliko je od toga višak. Otvara se dugmetom sa diskom gore desno ili iz menija File.
- Dugme „Obriši…“ prvo pokaže šta se briše. Biraš „Obriši samo višak“, posle čega rils i dalje može da se menja, ili „Ostavi samo video“.
- Originalni snimci, glas, muzika, tekstovi i poslednji izvezen video se nikad ne brišu. Rils koji nije izvezen ne može da se očisti.
- Obrisano ide u Trash kao jedan folder. Ako brisanje ne uspe, sve se vraća na svoje mesto.

## [0.10.0] - 2026-12-24
- Kad se u snimku čuje govor kog nema u tekstu, program upozori i napiše vreme. Na tom mestu stoji red „Govor bez teksta“. Možeš da ga isečeš ili da upišeš šta je rečeno.
- Dva susedna dela teksta koja su skoro ista sada su označena, i kad je jedan zapisan sa greškama. Pored prvog stoji „Iseci“. Tako se vide i ponavljanja bez pauze, koja program ne seče sam.
- Oba upozorenja su samo predlog. Ništa se ne seče dok ne klikneš.

## [0.9.1] - 2026-12-24
- Ispravljeno: tačka u „u 20. veku“, „npr. more“ i „U.N. expert“ više ne prekida rečenicu. Tekst i titl ostaju u jednom delu, a kadar se ne menja usred misli.
- U titlu od nekoliko reči redni broj zadržava tačku.

## [0.9.0] - 2026-12-24
- Kad se rečenica ili nekoliko reči ponove zbog greške, u rilsu ostaje samo poslednji pokušaj. Raniji ne ulazi ni u sliku, ni u zvuk, ni u titl.
- Program prepoznaje rečenicu prekinutu na pola, ispravljenu reč, više pokušaja zaredom, pauzu ili poštapalicu između njih i ponavljanje u sledećem snimku.
- Raniji pokušaji ostaju precrtani u tekstu, svaki u svom redu. „Vrati“ ih vraća u rils.
- Kad dve rečenice počinju isto, a završavaju se drugačije, program ne seče sam. Pored prve stoji „Iseci“, pa ti odlučuješ.
- Kad je ista rečenica izgovorena dva puta, model za govor je ume da zapiše samo jednom. Program sada nađe glas koji je ostao bez teksta i presluša ga ponovo.
- Ispravljeno: prepoznavanje govora i pravljenje pregleda povremeno su ostajali zaglavljeni bez kraja.
- Važi za nova prepoznavanja. Za tekst koji već postoji klikni „Prepoznaj ponovo“.

## [0.8.1] - 2026-12-23
- Ispravljeno: kad se na srpskom priča sa dužim pauzama, program je preskakao cele rečenice. Sada prvo nađe gde neko govori, pa svaku celinu prepoznaje zasebno. Na probnom snimku sa pet rečenica broj pogrešnih reči pao je sa 59 na 16 od 101.
- U tišini, šumu i muzici program više ne upisuje izmišljene reči. Ako u snimku niko ne priča, to jasno napiše.
- Početak prve reči se više ne odseca.
- Preuzimanje velikog modela nastavlja tamo gde je stalo, i kad veza pukne i kad se program zatvori.

## [0.8.0] - 2026-12-23
- Modeli za govor su u programu. Prepoznavanje radi odmah posle instalacije, bez dodatnog preuzimanja.
- Srpski i engleski imaju svaki svoj mali model od 190 MB. Rade oko tri puta brže od velikog.
- Veliki model (574 MB) je po izboru. Preuzima se klikom ispod srpskog teksta ili u podešavanjima, gde se i briše. Ko ga već ima, nastavlja da ga koristi dok ga ne isključi ili obriše.
- Instalacija preuzima oko 400 MB. Sledeća ažuriranja preuzimaju oko 50 MB, jer modeli ostaju na Mac-u.
- Kad veza pukne, instalacija nastavlja preuzimanje tamo gde je stala.

## [0.7.0] - 2026-12-23
- Program radi i na macOS 13 (Ventura), od verzije 13.3. Ranije je tražio macOS 14.
- Prepoznavanje govora je prevedeno za macOS 13.3.
- Početni ekran bez rilsova je nacrtan iznova, jer stari deo ne postoji na macOS 13.
- Provereno na macOS 26. Proba na Mac-u sa macOS 13 tek sledi.

## [0.6.1] - 2026-12-23
- Prekinuta instalacija ili ažuriranje više ne ostavlja preuzete fajlove na Mac-u. Ostaci starijih prekinutih pokušaja se brišu pri sledećem.
- Ako se ažuriranje prekine tokom zamene programa, stara verzija se vraća na mesto.

## [0.6.0] - 2026-12-23
- Izgled programa: kao sistem, svetla ili tamna. Na početku prati izgled Mac-a. Bira se u podešavanjima ili u meniju View.
- Instalacija dodaje u FilmCraft i raspored „Desktop 16/9“. Početni ostaje „Mobilni 9/16“.
- Podešavanja imaju dva dela: Program i Profili.
- Rils prenet sa drugog Mac-a pokazuje ime svog profila.

## [0.5.0] - 2026-12-23
- Komanda za instalaciju dodaje u FilmCraft raspored „Mobilni 9/16“ i postavlja ga kao početni. Postojeći rasporedi ostaju.
- Instalacija ispisuje da li je FilmCraft već tu ili ga dodaje.
- Tutorijal ima nov korak: kako izgleda rils u FilmCraft-u.

## [0.4.0] - 2026-12-23
- Novi rils: upišeš ime, a program pravi folder sa svim podfolderima i otvara ga.
- Mesto za nove foldere se bira jednom i pamti.
- Program sam primeti nove fajlove u folderima, bez dugmeta „Osveži“.
- Prazan rils pokazuje šta ide u koji folder. Klik otvara taj folder.

## [0.3.0] - 2026-12-23
- Instalacija jednom komandom u Terminalu. Ako FilmCraft nedostaje, instalira se i on.
- Provera nove verzije iz programa i ažuriranje jednim klikom. Provera pri pokretanju je isključena dok je ne uključiš.
- Tutorijal u programu, korak po korak, u posebnom prozoru pored aplikacije.
- Početni profili se zovu Srpski i Engleski. Postojeći profili ostaju kakvi jesu.
- Posle pravljenja prozor skoči na gotov rils.

## [0.2.0] - 2026-12-23
- Brzi pregled rilsa u aplikaciji, sa automatskom kontrolom crnih kadrova, trajanja i glasnoće.
- Zamena jednog kadra klikom. Ostali kadrovi i ritam ostaju isti.
- Tri verzije istog rilsa: A po izboru, B brža sa drugim početkom, C sa trećim početkom.
- Predlog tri naslovne slike, sa tekstom po želji.
- Nacrt opisa objave sa hashtag-ovima, spreman za kopiranje.
- Šabloni: putopis, saveti, pre i posle, ponuda, izjava klijenta.
- Umeci u donjem okviru, preko celog ekrana ili naizmenično.
- Blago uvećanje na spojevima u govoru, tihi zvučni efekti i završni kadar sa pozivom.
- Odvojeno snimljen mikrofon se sam poravnava sa snimkom kamere.
- Program pamti snimke iz poslednjih pet rilsova i daje prednost drugima.
- „Napravi sve“ može da radi bez čekanja na pregled teksta. Mac tada ne ide na spavanje.
- Folder u kome je više rils foldera dodaje sve odjednom.
- Font, boja teksta i boja detalja biraju se za svaki rils.
- Izbor za pesmu: u videu ili dodata u Instagramu.
- FilmCraft se otvara tek na dugme.
- Nova ikonica.

## [0.1.0] - 2026-12-23
- Prva verzija: aplikacija za Mac koja od foldera sa materijalom pravi FilmCraft projekat za rils 1080×1920, 30 sličica u sekundi.
- Prepoznavanje govora na srpskom i engleskom, bez interneta posle prvog preuzimanja modela.
- Skraćivanje pauza, predlozi za poštapalice i ponavljanja, ispravljanje teksta pre montaže.
- Titl u dva stila, u zoni „space on screen“ kad se priča u kameru, inače u donjem okviru.
- Kadrovi u ritmu muzike ili govora, pet nivoa ritma i najjači deo pesme.
- Muzika se stišava pod glasom, a limiter čuva vrh zvuka na -1 dB.
- Blag automatski balans belog i ujednačavanje osvetljenja.
- Dva profila, za srpski i engleski. Više rilsova odjednom.
