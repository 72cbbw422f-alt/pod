# Poddy – färdigställandeplan

Aktuell arbetsordning: först en ren visuell färdigställning av iPhone-appen. Funktioner, datamodell och tekniska förbättringar parkeras tills designen är uttryckligen godkänd.

## 1. Podcastarkiv: All och Current
- [x] All visar hela avsnittsarkivet.
- [x] Oaktiverade arkivavsnitt visas nedtonade.
- [x] Current visar avsnitt som användaren aktivt valt, oberoende av Inkorgens status.
- [x] Plus lägger avsnittet i Current och Inkorgen samt startar nedladdning.
- [x] Nya avsnitt från prenumererade poddar ligger kvar i All tills användaren väljer plus.
- [x] Arkivavsnitt aktiveras aldrig automatiskt.
- [x] Uppdateringar bevarar urval och undviker dubbletter.

## 2. Inställningar – globalt och per podcast
- [x] Global inställningsvy med standardhastighet och Voice Boost.
- [x] OPML-import och export från globala inställningar (inklusive Overcast-kompatibla prenumerationslistor).
- [x] Inställningar per podcast med möjlighet att åsidosätta standard (grundläggande inställningsfält och vy finns; verifiera full effekt i respektive flöde).
- [x] Följ nya avsnitt och notiser: av/på (grundflöde implementerat; verifiera behörighets- och notisfall).
- [x] Fäst podcast högst upp.
- [x] Separat sortering för Current och All.
- [x] Automatisk nedladdning per podcast (grundflöde implementerat; granska gräns- och felhantering).
- [x] Automatisk radering efter lyssning och avsnittsgräns (inställningar finns; verifiera konsekvent beteende).
- [x] Hoppa över intro/outro med individuella tidsinställningar (kopplat till uppspelningen; kräver praktiskt test med korta/långa avsnitt och återupptagning).
- [ ] Välj målspellistor: Inkorgen, Queue och Ej påbörjade.

## 3. Inkorgen
- [x] Avsnittsmeny med Kö, Spara, Lägg i lista, Hämta och Markera som lyssnat.
- [x] Nya avsnitt aktiveras inte automatiskt i Inkorgen.
- [x] Plus startar en omedelbar nedladdning; misslyckad nedladdning kan försökas igen.
- [x] Inga avsnitt hamnar i Inkorgen utan aktivt val.
- [x] Manuellt valda avsnitt hamnar i Inkorgen och Current.
- [ ] Samlad lista med omslag, titel, podcastnamn och datum.
- [ ] Tydlig nedladdningsstatus, fel och möjlighet att försöka igen.
- [ ] Svepgester för lyssnat/arkivera.
- [ ] Dubblettskydd.

## 4. Spellistor och spelare
- [ ] Queue – användarens egen lyssningskö.
- [ ] Ej påbörjade – avsnitt som inte har börjat spelas.
- [ ] Downloads – lokalt nedladdade avsnitt.
- [ ] Synkroniserad status mellan spellistor och avsnitt.
- [ ] Stabil spelare och minispelare.
- [ ] Uppspelningshastigheter, Smart Speed och Voice Boost.
- [x] Intro/outro-inställningar skickas från respektive podcast till spelaren (praktisk verifiering återstår).

## 5. Design och användarupplevelse
- [ ] Gå igenom samtliga vyer mot godkänd Poddy-design (pågår; komplett designgranskning återstår).
- [x] Minispelaren placeras högst upp i innehållsytan, ovanför vyns innehåll och fri från den nedre huvudnavigationen.
- [x] Podcastbeskrivningar i podcastdetaljen visas i tre rader som standard med Läs mer/Visa mindre.
- [ ] Upptäck byggs enligt ursprungspresentationen: sökfält, ämnesfilter, stor redaktionell hero, redaktionens tips och visuella kategorikort.
- [ ] Förinställda smarta listor i Overcast-stil: Påbörjade, Nedladdat, Pågående och Stjärnmärkta, med innehåll som härleds från avsnittens verkliga status.
- [ ] Podcastdetaljens omslag, metadata och avsnittslista justeras mot Overcast-referensen.
- [ ] Inkorg, bibliotek och kö får samma varma, luftiga Studio Edition-form med tydlig orange signaturfärg.
- [ ] Modern, ljus och ren Apple-känsla.
- [ ] Konsekvent typografi, avstånd, ikoner och komponenter.
- [ ] Stabil laddning av podcastomslag och bilder.
- [ ] Tydlig visuell skillnad mellan Inkorgen, Current och All.
- [x] Global inställningsingång och OPML-hantering; återstående podcastspecifika inställningar och nedladdningsregler är fortsatt öppna.
- [x] Minispelaren kan svepas nedåt för att döljas.
- [ ] iPhone-genomgång följd av iPad-anpassning.

## 6. Kvalitetssäkring och testbygge
- [x] Gamla automatiska Inbox-val rensas vid nästa feeduppdatering.
- [ ] Datamodell och säker migrering av befintliga poster (måste verifieras på en installation med befintliga data).
- [ ] Tester för prenumeration, uppdatering, urval, nedladdning och spellistor.
- [ ] Tester för globala och individuella inställningar.
- [ ] Felhantering för saknade eller trasiga ljudfiler.
- [ ] Prestanda, laddningstider och bildhämtning.
- [ ] Slutlig genomgång av hela appen.
- [ ] Bygg testversion och genomför ett samlat praktiskt test (först efter uttryckligt designgodkännande).

## Grundregler
1. Prenumeration hämtar hela arkivet men aktiverar inte äldre avsnitt.
2. Nya publicerade avsnitt läggs till i All men blir inte aktiva förrän användaren trycker på plus.
3. Plus på ett arkivavsnitt lägger det i Current och Inkorgen och startar nedladdning.
4. En podcastinställning kan åsidosätta den globala standardinställningen.
5. Ingen funktion får skapa dubbletter eller radera arkivposten när ett avsnitt tas bort från en lista.


## Godkända visuella referenser – 2 december 2026
Den ursprungliga samlade Poddy-presentationen med fem iPhone-vyer är primär designkälla. De senare Overcast-bilderna kompletterar den med beteende- och detaljreferenser:
1. Upptäck: varmvit redaktionell startsida med stor rubrik, sökfält, ämneschips, hero-banner, redaktionens tips och färgkodade kategorikort.
2. Podcastdetalj: omslag och metadata överst, kort beskrivning med Läs mer, därefter avsnittslista med tydliga uppspelnings- och köåtgärder.
3. Inkorg: stor rubrik och antal, lugnt tomtillstånd med förklarande text.
4. Bibliotek/Home-inspiration: mörk referens med smarta listor som Påbörjade, Downloaded, In Progress och Starred samt Current/All-växling. Översätts till Poddys ljusa varma formspråk, inte till mörk färgpalett.
5. Samlad Poddy-presentation: huvudritningen för hela appens visuella uttryck. Varmvit/krämfärgad bas, orange signaturfärg, stora rundade omslag, tydlig typografi, separat mörk spelare. Huvudnavigationen har fyra flikar: Inkorg, Upptäck, Bibliotek och Kö. Spelarvyn är en egen skärm, inte en flik.

Viktiga beteendekrav:
- Minispelaren ska ligga högst upp i innehållsytan och aldrig täcka bottennavigationen.
- Avsnittsmenyn ska expandera inline direkt under valt avsnitt (inte vara en fristående popup); endast ett avsnitt expanderat åt gången.
- Podcastbeskrivningen ska vara kort i standardläge med Läs mer.
- Smarta standardlistor ska vara dynamiska och baseras på status/nedladdning/progress/stjärnmärkning, inte statiska exempel.
- Upptäck ska återskapa den redaktionella uppbyggnaden i första presentationen.
- Huvudnavigationen ska följa originalpresentationens fyra flikar: Inkorg, Upptäck, Bibliotek, Kö. Ingen separat Hem- eller Mer-flik i huvudnavigationen.


## Designavgränsning – uttryckligen INTE Poddy (2 december 2026)
Användaren har visat en Dribbble-referens med tre iPhone-skärmar (Content / orange discovery / Library) och uttryckligen markerat att detta inte är önskad riktning.
- Använd INTE den sterila, experimentella Dribbble-stilen med stora tomma ytor, asymmetrisk redaktionell layout eller dess grå/vita/orange färgsättning som övergripande designsystem.
- Den bilden är en negativ referens/exkludering, inte en designinspiration att efterlikna.
- Fortsätt följa den tidigare godkända Poddy-presentationen: varmvit/krämfärgad bas, orange signaturfärg, tydlig lättläst typografi, rundade podcastomslag och innehållskort, luftig men informationsrik layout, tydliga flikar Inkorg/Upptäck/Bibliotek/Kö samt separat mörk uppspelningsvy.
- Upptäck ska specifikt följa den första Poddy-presentationens uppbyggnad med sök, ämnesfilter, stor podcastbanner, redaktionens tips och kategorikort.


## Arbetsläge – funktionell färdigställning inför build 28
Användarens senaste prioritering är att få med så mycket som möjligt av den planerade funktionaliteten i samma bygge. Fortsätt därför med både funktioner, teknisk kvalitet och den godkända visuella riktningen. Prioritera fungerande flöden framför kosmetiska deljusteringar. Skjut endast upp sådant som kräver separat enhetstestning eller där implementationen riskerar uppspelning, befintliga data eller stabilitet. Inga funktioner som inte uttryckligen efterfrågats får läggas till.


## Teknisk uppföljning – 5 december 2026
- [x] Huvudnavigationen är korrigerad till exakt fyra flikar: Inkorg, Upptäck, Bibliotek och Kö. Den separata Hem-fliken är borttagen.
- [x] Feed-uppdateringens notis- och automatnedladdningssteg använder nu en gemensam hämtning av feedens avsnitt i stället för en SwiftData-fråga per nytt avsnitt.
- [x] Podcastomslag hämtas till temporär fil och skalas ned direkt från disk. Fullupplösta bilddata hålls inte längre i minnet; filer över 20 MB avvisas och temporärfilen städas bort.
- [x] Bibliotekets nya avsnitt räknas nu i en enda genomgång av de aktiva avsnitten i stället för att filtrera hela listan separat för varje podcast.
- [x] OPML-importen använder nu den dedikerade arkivimporten i stället för vanlig feed-uppdatering. Import av stora podcastlistor triggar därmed inte notiser eller automatiska ljudnedladdningar för varje feed.
- [x] RSS-hämtning strömmas nu från nätverket med en strikt 20 MB-gräns under själva överföringen. Överstora svar avvisas innan hela innehållet byggs upp i minnet; tomma svar och HTML-felsidor avvisas också.
- [x] OPML-filer kontrolleras mot en 20 MB-gräns innan innehållet läses in. Stora eller tomma filer avvisas med ett begripligt fel i stället för att orsaka onödig minnesbelastning.
- [x] Kövyn bygger nu uppslagsindex för avsnitt och positioner. Radvis uppslagning och beräkning av kötid undviker upprepade linjära sökningar när kön växer.
- [x] Nedladdning av omslagsbild till iOS-spelarens låsskärmsinformation strömmas nu med en gräns på 5 MB och kontrollerad bild-MIME-typ.
- [x] Kapitelmetadata hämtas med en gräns på 2 MB; stora svar och HTML-felsidor ignoreras i stället för att läsas in obegränsat.
- [x] Podcastomslag i listvyer hämtas strömmande med en gräns på 20 MB och kontrollerad bild-MIME-typ; bilden skalas ned till miniatyr innan den läggs i bildcachen.
- [x] Feedarkivet använder nu uppslagsordbokens värden för att bevara manuella inkorgsval, utan att samtidigt behålla en extra array med samtliga befintliga avsnitt.
- [x] RSS-parserns avkodning av numeriska HTML-entiteter kontrollerar nu ersättningsintervallet utan force unwrap; ogiltiga Unicode-skalärer lämnas orörda i stället för att riskera krasch.
- [x] Regressionstester tillagda för ogiltiga Unicode-skalär-entiteter samt borttagning av script- och style-innehåll ur poddbeskrivningar.
- [x] CI-fel åtgärdat: `URLResponse.expectedContentLength` är en icke-valfri `Int64`; RSS-gränskontrollen använder nu korrekt direkt jämförelse.
- [x] Uppspelningsfelens diagnostik bygger nu feltext utan force unwrap; saknad eller tom serverkommentar hanteras säkert.
- [x] OPML-importen visar nu löpande förlopp med antal och aktuell podd; slutresultatet redovisar både lyckade och misslyckade flöden.
- [x] Nedladdningsvyn sparar nu SwiftData endast när den faktiskt rensar saknade ljudfiler; regressionstest säkerställer att stale filmetadata tas bort utan att avsnittet eller dess Current-status raderas.
- [x] Återställning av senast spelade avsnitt återanvänder nu poddspecifika inställningar för intro- och outrohopp, precis som vanlig uppspelning. Ogiltig sparad uppspelningstid hanteras säkert och återställningen startar fortsatt pausad.
- [x] Uppspelningsposition sparas nu omedelbart när appen går till inaktivt läge eller bakgrunden, så att en eventuell iOS-suspendering inte behöver förlita sig på nästa femsekunders autosparning.
- [x] OPML-dubblettkontrollen normaliserar nu endast URL-scheme och värdnamn. Skiftlägeskänsliga feed-sökvägar och query-delar slås inte längre ihop av misstag; regressionstest täcker både värdnamn med olika skiftläge och två skilda feed-sökvägar.
- [x] IPA-arkivering och uppladdning körs endast vid manuell workflow_dispatch. Vanliga pushar och pull requests kan därmed inte skapa test-IPA automatiskt.
- [x] CI-kontroll av källträdet fram till commit `25dd1216`: workflow-run 1266 (iOS Simulator build och unit tests) avslutades med success. Arkivering och IPA-paketering hoppades över enligt designgrinden.
- [x] Uppdaterad CI-kontroll efter bibliotek-, import-, nedladdnings- och uppspelningsändringarna: workflow-run `47559238437` för commit `4483f350` avslutades med success, inklusive iOS Simulator build och samtliga unit tests. Den separata pull-request-körningen `47559245213` är fortfarande under behandling vid senaste kontroll.

Säkerhetsregel: ändringarna ovan påverkar inte SwiftData-modellens schema eller användarens befintliga podcastposter. Ingen datarensning eller migrering har utförts i denna uppföljning.


## Offline library performance pass
- Updated `DownloadsView` to collect each downloaded episode's file existence and size once per view render, then reuse that metadata for the storage summary and episode rows.
- Removed repeated per-row filesystem metadata lookups that multiplied work during SwiftUI body updates in large offline libraries.
- The cleanup path still clears only stale download metadata; it does not delete episode records or listening state.
- Validation: CI will run on the updated branch; no IPA archive is requested.


## Inbox rendering performance pass
- [x] Inbox filter counts (new, saved, in-progress) are now derived in a single pass over the already bounded inbox query instead of three independent full-array filters.
- [x] The visible episode filter is evaluated once per body update and reused by the list/header, avoiding repeated computed-property scans during the same render.
- [x] Playlist removal now resolves its selected episode directly by stable ID, so the action remains correct even when the episode is no longer in the currently selected filter.
- [ ] Verify the new inbox and downloads performance changes in the active simulator CI runs before considering this pass complete.


## Artwork correctness pass
- [x] Clear a row's previously displayed artwork when its artwork URL changes and the new image is not already cached. If the new request fails, the row now shows its placeholder rather than incorrectly retaining another podcast's cover.
- [ ] Verify artwork transitions and all recent inbox/downloads changes in simulator CI and on-device testing.


## OPML parser hardening
- [x] Explicitly disable external entity resolution in the OPML XML parser. Imported subscriptions are now derived only from the supplied document, matching the existing RSS parser's secure XML configuration.
- [ ] Verify the latest parser and UI changes through simulator CI and device testing.


## OPML export regression coverage
- [x] Added round-trip coverage for podcast titles containing ampersands, quotes and angle brackets, plus feed URLs containing query parameters and ampersands.
- [x] Added coverage confirming an empty subscription list cannot be exported as a valid OPML archive.
- [ ] Verify these tests in the next completed simulator CI run.


## Playback artwork memory pass
- [x] Downsample remote podcast artwork used by iOS Now Playing/lock-screen metadata to a 512-pixel thumbnail before creating the UIImage. The compressed download remains capped at 5 MB, and the original high-resolution image is no longer fully decoded into memory during playback startup.
- [ ] Verify artwork display and playback startup in simulator/device testing.


## OPML external-entity regression test
- [x] Added a regression test with a declared external XML entity referencing a local file. The parser must not resolve it into a feed URL; the import must reject the document as containing no valid feeds.
- [ ] Verify the new test in the active simulator CI run.


## Queue presentation pass
- Updated queue episode rows to use inset, rounded surface cards with more deliberate internal padding and vertical separation, replacing the flat full-width row/divider treatment.
- Presentation-only change: queue ordering, playback, persistence, and data models are unchanged.
- Commit: 5d1713dfbe33523d6f426e65b2d2cd7a957e1a09. CI verification pending.


## Library presentation pass
- Updated podcast subscription rows to use inset rounded surface cards with consistent padding and spacing, aligning the Library list with the refreshed Queue row treatment.
- Presentation-only change: subscription ordering, search, counts, navigation, and stored data are unchanged.
- Commit: a5732249c01fae7079b4139ccfc498238825af8d. CI verification pending.


## Podcast detail presentation pass
- Updated episode rows inside an individual podcast to use the same inset rounded surface treatment as the Library and Queue lists.
- Presentation-only change: episode selection, active/all filtering, playback, download actions, and queue operations are unchanged.
- Commit: 9ba4326e5f57645f5ec95f0146f1def5284f229c. CI verification pending.
