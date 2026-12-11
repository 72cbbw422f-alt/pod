# PODDY – EN SAMLAD ARBETSPLAN OCH REGRESSIONSLOGG

Senast uppdaterad: 2026-12-10
Aktiv utvecklingsgren: `main`
Jämförelseinstallation: Poddy 1.2 (build 49), uppladdad IPA `Poddy_1.2_signed.ipa`.
Aktuellt CI-bygge: Poddy 1.3 (build 75), unsigned artifact från run 48656341381 på commit `870aa550924a29e8b9787453192241b9ac3c4a89`. Simulatorbygge, 74 enhetstester, arkivering, paketering och uppladdning är godkända. Detta är inte samma sak som praktiskt godkänd enhetstestning.

## Arbetsregler – gäller hela projektet
1. Allt arbete och alla godkända ändringar samlas på `main`. Inga parallella utvecklingsspår eller sidogrenar används som källa för nya ändringar utan uttryckligt beslut.
2. Denna fil är den enda masterplanen. Nya krav, beslut, buggar, testresultat och kvarstående punkter dokumenteras här – inte i separata checklistor.
3. Bevara befintliga funktioner och användardata. Ingen datamigrering, databasväxling eller rensning utan verifierad migreringsplan och säkerhetskopia.
4. Ändra inte Poddy-databasens privata placering: `Library/Application Support/Poddy/PoddyStore.store`, konfiguration `PoddyPrivateStore`, CloudKit avstängt. Ingen App Group-delad SwiftData-store.
5. Ingen funktion räknas som klar bara för att koden finns. Kräv relevanta automatiska tester och praktisk kontroll där hårdvara, notiser, bakgrundsläge, nätverk eller ljud krävs.
6. Ingen ny IPA lämnas som testklar innan simulatorbygge, tester, arkivering, paketering och artefakt har verifierats. Ange alltid versions- och buildnummer.
7. Samla relaterade förbättringar i genomtänkta leveranser. Undvik en IPA per liten ändring.

## Aktuell regressionsbas – jämför mot installerad build 49
Följande problem rapporterades efter installationen av build 49 och ska betraktas som öppna tills de är verifierade åtgärdade:

- Gemensamma inställningar för alla poddar saknades eller var ofullständiga, trots att motsvarande inställningar fanns per podd.
- Globala inställningar för mobildata och automatiska nedladdningar av nya avsnitt.
- Podcastomslag laddades ibland och försvann sedan.
- Upptäck – särskilt Nya och Populära – upplevdes som långsamt/laggigt.
- Personliga rekommendationer i Upptäck försvann eller visade fel innehåll i tidigare iterationer.
- Appen upplevdes generellt segare och mer instabil än föregående fungerande version.
- Notiser om nya avsnitt ska vara tydliga och inte skapa en rörig mängdavisering; användarens önskemål var en notis per nytt avsnitt.

### Krav: globalt och per podd
Varje relevant inställning ska ha två likvärdiga och tydliga lägen: **Globalt** eller **Individuellt**.

- Globalt: podden läser och använder det aktuella värdet från Poddys globala inställning. När det globala värdet ändras slår ändringen igenom endast på poddar som uttryckligen följer globalt.
- Individuellt: podden använder sitt eget sparade värde och påverkas aldrig av ändringar i den globala inställningen.
- Växling från individuellt till globalt sker endast genom ett uttryckligt val för den aktuella podden. Det individuella värdet lämnas orört i lagringen så att det kan återanvändas om användaren senare väljer individuellt igen.
- Växling från globalt till individuellt skapar ett eget värde för podden. UI:t ska göra det tydligt vilket värde som används.
- Nya prenumerationer kan som standard följa globala värden, men befintliga individuella inställningar får aldrig automatiskt ersättas eller masskonverteras.
- Ingen global ändring får skriva om individuella värden. Ingen automatisk massåtgärd ska ändra läget på befintliga prenumerationer.

Detta är en strikt arv-/override-modell, inte en funktion för att synkronisera eller skriva över alla poddars värden.

Kontrollera och implementera konsekvent för:
- Tillåt nedladdning via mobildata (global policy; utred om per-podd-undantag behövs innan det läggs till).
- Automatisk nedladdning av nya avsnitt.
- Avsnittsnotiser.
- Radera efter lyssning.
- Gräns för antal automatiskt nedladdade avsnitt.
- Standardhastighet och Voice Boost.
- Hoppa över intro och outro.
- Radera efter lyssning.
- Eventuella övriga inställningar som finns per podd men saknar motsvarande global standard.

Viktigt: globalt och individuellt är två uttryckliga lägen per inställning och podcast. Globalt värde gäller bara poddar som valt globalt; individuella värden är helt fristående och får aldrig ersättas av en global ändring. UI-text och implementation måste säga samma sak. Befintliga individuella värden och lägen får inte tyst ändras vid migrering.

- 2026-12-09: Globala/individuella lägen för uppspelningshastighet och Voice Boost tillagda. Individuella värden lagras separat och bevaras när podden växlar tillbaka till globalt. Spelarändringar skrivs till rätt nivå. SwiftData-migrering, UI-beteende, återupptagen uppspelning och CI behöver verifieras. SwiftData-migrering, UI-beteende, återupptagen uppspelning och CI behöver verifieras innan funktionen räknas som klar.

## Verifieringsstatus
- [x] Installerad jämförelsefil identifierad: 1.2 / build 49.
- [x] Nuvarande main kan byggas för iOS Simulator.
- [x] Nuvarande main:s enhetstester passerar i CI.
- [x] CI kan arkivera och paketera unsigned IPA; artifact Poddy-1.3-build52-unsigned finns från run 1831.
- [ ] Jämför samtliga relevanta vyer och inställningar i build 49 med nuvarande main.
- [ ] Fullständig matris för globalt/per-podd-inställningar inklusive faktisk effekt i nedladdning, notiser och uppspelning.
- [ ] Testa befintliga prenumerationer efter uppgradering utan att ändra användarens val.
- [ ] Testa omslag över omstart, feed-refresh och långsam/otillgänglig nätverksanslutning.
- [ ] Mät och åtgärda prestanda med stort bibliotek (10 000+ avsnitt).
- [ ] Testa Upptäck: Nya, Populära, kategorier och lyssningsbaserade rekommendationer.
- [ ] Testa notiser med flera nya avsnitt och iOS-behörigheter.
- [ ] Testa bakgrundsuppdatering, bakgrundsljud, låsskärm och återupptagning på fysisk iPhone.
- [ ] Slutlig regressionskontroll och samlat testbygge.

## Ändringslogg

- 2026-12-10: CI-bygget för commit `c8ac9bba` stoppade i Swift-kompileringen på grund av en kvarvarande del av den gamla manuella "markera som lyssnat"-åtgärden. Den felaktiga restkoden är borttagen i commit `08ef66c`; nytt bygge och tester måste bekräfta rättningen innan leverans.

- 2026-12-10: Manuell åtgärd för att markera avsnitt som lyssnat använder nu samma podcastspecifika princip för radering efter lyssning som uppspelningsslut: ljudfilens metadata sparas först, filen raderas därefter, och metadata återställs om filraderingen misslyckas. Manuellt sparade avsnitt skyddas. CI-verifiering återstår.
- 2026-12-10: Automatisk nedladdningsgräns korrigerad i `PodcastLibraryService`. Gränsen räknar nu befintliga, giltiga automatiska nedladdningar per podcast innan nya kandidater väljs. Manuellt sparade avsnitt räknas inte. Saknade filer med gammal sökvägsmetadata blir åter nedladdningsbara. Lyssnade avsnitt följer podcastens inställning: när radering efter lyssning är avstängd ligger befintliga filer kvar och räknas i kvoten; när den är på laddas lyssnade avsnitt inte ned igen. Obegränsat (`0`) ger fortsatt ingen gräns. Regressionstesterna är uppdaterade för dessa fall. Simulatorbygge och tester måste passera innan ändringen betraktas som verifierad.
- 2026-12-09: Datamodell och funktionell koppling för globala standarder för radering efter lyssning och avsnittsgräns tillagda. Nya prenumerationer följer globalt; befintliga prenumerationer behåller individuella lägen och värden. Individuella inställningar påverkas inte av globala ändringar. CI och migrering med befintligt bibliotek måste verifieras innan detta betraktas som klart.
- 2026-12-09: Samlad masterplan och regressionsbas skapad i huvudplanen. Jämförelseinstallation är build 49. CI för 1.3 build 52 passerade simulatorbygge, enhetstester, arkivering, paketering och artifact-uppladdning. Inga påståenden om praktiskt enhetstest ännu.

---

## Tidigare funktions- och designplan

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


## Fast beslut: Inkorgen är enda notis- och avsnittsingången (2026-12-09)

- Den separata notissidan är borttagen och ska inte återinföras. Inkorgen är den enda samlade platsen för nya/olästa avsnitt. En diskret siffra på Inkorg-fliken visar antalet olästa avsnitt.
- Ett avsnitt som har lagts i Inkorgen ska ligga kvar tills användaren själv väljer att ta bort/arkivera det eller aktivt markerar det som lyssnat.
- Att öppna, läsa, spela, pausa, uppdatera flöden eller starta om appen får inte i sig ta bort avsnittet ur Inkorgen.
- Att spela klart ett avsnitt får inte automatiskt tolkas som att användaren aktivt har markerat det som lyssnat. `ContentView.markCurrentEpisodePlayed()` sätter `isPlayed = true` men lämnar `isInInbox` oförändrad. Den uttryckliga åtgärden ”Markera som lyssnat” är det som tar bort avsnittet ur Inkorgen.
- Den uttryckliga åtgärden “Markera som lyssnat” (inklusive “Markera alla som lyssnade”) får markera avsnittet som lyssnat och ta bort det ur Inkorgen.
- Den uttryckliga åtgärden “Ta bort/Arkivera” får ta bort avsnittet ur Inkorgen utan att radera avsnittets arkivpost eller ljudfil oavsiktligt.
- Behåll avsnittets inkorgsstatus över feed-refresh, appomstart, uppspelning och uppgradering. Testa även återställning av inkorgsstatus efter databas-save-fel.
- Ingen separat notissida, notisflik eller ersättande separat vy får läggas till. Nya avsnittsnotiser och badge ska leda användaren till Inkorgen.

### Testkrav för Inkorgen
- [ ] Spela ett inkorgsavsnitt till slut: det ska ligga kvar tills användaren aktivt hanterar det.
- [ ] Pausa eller avbryt uppspelning: avsnittet ligger kvar.
- [ ] Starta om appen och uppdatera RSS-flöden: avsnittet ligger kvar.
- [ ] “Markera som lyssnat” tar bort det ur Inkorgen och markerar det som lyssnat.
- [ ] “Markera alla som lyssnade” hanterar endast de avsnitt som visas i den avsedda inkorgsfiltreringen.
- [ ] “Ta bort/Arkivera” tar bort det ur Inkorgen men bevarar arkivposten.
- [ ] Inkorgsbadgen räknar olästa inkorgsavsnitt och uppdateras konsekvent.

- 2026-12-09: Inkorgen korrigerad i koden: uppspelningsslut får markera avsnittet som lyssnat men lämnar kvar dess inkorgsflagga. Inkorgens Nya-lista och badge räknar nu alla inkorgsposter, även automatiskt färdigspelade, tills användaren uttryckligen markerar som lyssnat eller arkiverar. Simulator-/CI-verifiering återstår.

- 2026-12-10: Hittade och rättade en inställningsmiss i Inkorgen: åtgärden ”Markera som lyssnat” använde tidigare bara poddens lokala värde för ”Radera efter lyssning” och ignorerade global standard när podden följde gemensamma inställningar. Inkorgen använder nu samma effektiva globala/per-podd-värde som uppspelningsvyn. Detta påverkar endast hanteringen av lokala ljudfiler; inkorgs- och avsnittsdata bevaras. CI-verifiering återstår.

- 2026-12-10: Samlat beräkningen av effektiv inställning för ”Radera efter lyssning” i `PodcastSubscription.effectiveDeleteAfterListening(globalDefault:)`. Uppspelning och Inkorg använder nu samma funktion. Regressionstest täcker både global standard och individuella poddöverstyrningar. Korrigerade även en föråldrad kravrad i planen som felaktigt beskrev uppspelningsslutets Inkorgsbeteende. CI-verifiering återstår.


## Verifiering – 10 december 2026 (build 75, commit 9a35109)

- GitHub Actions-run 48608165396, försök 2, slutfördes med `success` på commit `9a35109edf494bf73197764b4caffe0119eb4d4f`.
- Simulatorbygge, enhetstester, arkivering, unsigned IPA-paketering och artefaktuppladdning passerade.
- Enhetstester: 72 tester, 0 fel.
- Artefakt skapad: `Poddy-1.3-build75-unsigned` (artefakt-ID 16438817196). Den är en CI-artefakt och inte ett användartestat eller slutligt godkänt testbygge.
- Verifierade ändringar i denna commit: gemensam effektiv global/per-podd-inställningshantering och begränsade SwiftData-frågor för oläst inkorgsbadge samt Upptäck-historik (max 300 poster i historikfrågan).
- Kvar: fysisk enhetstestning, fullständig regression mot build 49 och användarens funktionskrav. CI-varningar finns kvar i säkerhetskopieringskod och byggkonfiguration; de ska granskas separat och får inte döljas genom att bara undertrycka varningar.
- Nästa tekniska fokus: ge automatisk nedladdning diagnostik och en begriplig återförsöksväg. Nuvarande `addOrRefresh` fångar individuella nedladdningsfel och fortsätter utan att exponera orsaken i gränssnittet. Undvik SwiftData-schemaändring tills migrationspåverkan är utredd.


## Verifiering – 10 december 2026 (build 75, commit 7253792)

- GitHub Actions-run 48621471187 slutfördes med `success` på commit `7253792a884c90c3f764a2209fab6c96348eee49`.
- Simulatorbygge, enhetstester, arkivering, unsigned IPA-paketering och artefaktuppladdning passerade.
- Enhetstester: 74 tester, 0 fel.
- Artefakt skapad: `Poddy-1.3-build75-unsigned`, artefakt-ID 16443827169. Detta är en CI-artefakt, inte ett praktiskt testat eller slutligt godkänt bygge.
- Denna ändringsserie innehåller diagnostik för misslyckade automatiska nedladdningar: felorsak sparas per avsnitt utan SwiftData-schemaändring, visas i Nedladdningar och kan återförsökas manuellt. Felstatus rensas efter lyckad automatisk eller manuell nedladdning.
- Tester för lagring och rensning av nedladdningsfel ingår i de 74 godkända testerna.
- Fortfarande ej verifierat på fysisk iPhone: faktisk automatisk nedladdning, bakgrundsbehandling, nätverksbegränsningar och återförsöksflödet i UI.
- Omslagsproblemet och rapporterad scroll-/trycklagg är fortfarande öppna. Ingen osäker omslagscache-omskrivning har gjorts; nästa steg är att hitta reproducerbar orsak och mäta prestanda innan ändringar.
- Build 75 skickas inte som testklar enbart på grund av grön CI. Full regressionskontroll och samlad praktisk verifiering återstår.

## Verifiering – 10 december 2026 (build 75, commit 7b0dac1)

- GitHub Actions-run 48629755535, försök 2, slutfördes med `success` på commit `7b0dac15e6bb03e8e6b0376491a59015fef16425`.
- Simulatorbygge, enhetstester, arkivering, unsigned IPA-paketering och artefaktuppladdning passerade.
- Enhetstester: 74 tester, 0 fel.
- Artefakt: `Poddy-1.3-build75-unsigned`, artefakt-ID 16450009196, SHA-256 `edbe8553cfb25c92306486bb1ac513855631bc486bc23c09d620a253c124f291`. CI-artefakt, inte praktiskt testad eller godkänd för användartest.
- Regressionstest tillagt för att arkiverade automatiska Inbox-avsnitt (`isInInbox == false`) inte ska väljas för automatisk nedladdning igen.
- Kvarstående CI-varningar: oanvänd URL i `BackupManagementView.swift:166`, kod som aldrig körs i `PodcastStoreBackup.swift:192`, AppIntents-metadata utan AppIntents-beroende samt gränssnittsorientering/launch-konfiguration. Dessa är inte bevis på att funktionerna är fel, men ska granskas separat.
- Omslagsladdning, scroll-/trycklagg, automatisk nedladdning på fysisk iPhone och full regression mot build 49 är fortfarande öppna. Grön CI ersätter inte dessa tester.


## Verifiering – 10 december 2026 (build 75, omslagsbelastning per aktiv flik)

- GitHub Actions-run 48641252687 slutfördes med `success` på commit `40cf12fcd9fc4d7607acca706cbf8a23e429cb3f`.
- Simulatorbygge, enhetstester, arkivering, unsigned IPA-paketering och artefaktuppladdning passerade.
- Enhetstester: 74 tester, 0 fel.
- Artefakt: `Poddy-1.3-build75-unsigned`, artefakt-ID 16453384639, SHA-256 `df271568e49a04b2a187676243a9845a2fde6d29a88c3acf00748508208fd268`. Detta är en CI-artefakt, inte en praktiskt testad eller användargodkänd IPA.
- Ändringen pausar nya omslagsladdningsuppgifter i inaktiva, redan monterade flikar och aktiverar dem när respektive flik blir aktiv. Den begränsar därmed konkurrerande bildarbete men bevisar inte att hela omslagsproblemet är löst.
- Kvar: fysisk iPhone-kontroll av omslagsladdning, scroll-/tryckrespons, faktisk automatisk nedladdning/bakgrundsarbete och full regression mot build 49.
- Kvarstående byggvarningar: oanvänd URL i `BackupManagementView.swift:166`, kod som aldrig körs i `PodcastStoreBackup.swift:192`, AppIntents-metadata utan AppIntents-beroende samt orienterings-/launch-konfigurationsvarningar. De ska granskas separat.


## Verifiering – 10 december 2026 (build 75, bakgrundsdeklaration)

- GitHub Actions-run 48649824173 slutfördes med `success` på commit `f0c2b260837f66648a56a2252e2d3ebdaaf765eb`.
- Simulatorbygge, enhetstester, arkivering, unsigned IPA-paketering och artefaktuppladdning passerade.
- Enhetstester: 74 tester, 0 fel.
- Den arkiverade appens `Info.plist` verifierades i CI: `UIBackgroundModes` innehåller `audio`, `fetch`, `processing`; `BGTaskSchedulerPermittedIdentifiers` innehåller `se.poddy.app.refresh` och `se.poddy.app.downloads`.
- Artefakt: `Poddy-1.3-build75-unsigned`, ID 16458343414, SHA-256 `fde52d1c909812fee166456a4660e0b348e9e9588dd2a702f2b9d42e19c32fc8`. Detta är en CI-artefakt, inte en praktiskt testad eller användargodkänd IPA.
- Kvar: faktisk bakgrundskörning och automatiska nedladdningar måste verifieras på fysisk iPhone; iOS bestämmer när BGTask får köras.
- Omslagsproblemet, scroll-/trycklagg och full regression mot build 49 är fortfarande öppna.


## Verifiering – 10 december 2026 (build 75, aktiv flik och detaljräkning)

- GitHub Actions-run 48656341381, försök 3, slutfördes med `success` på commit `870aa550924a29e8b9787453192241b9ac3c4a89`.
- Simulatorbygge, samtliga enhetstester, arkivering, unsigned IPA-paketering och artefaktuppladdning passerade.
- Enhetstester: 74 tester, 0 fel.
- Artefakt: `Poddy-1.3-build75-unsigned`, ID 16462707078. CI-artefakt; inte praktiskt testad eller användargodkänd IPA.
- Denna commit minskar upprepad beräkning av aktiva avsnitt i podcastdetaljens vy genom att beräkna antalet en gång i `body` och återanvända värdet i rubrik/väljare och avsnittsinnehåll. Standardvalet Aktiva och sorteringsbeteendet är oförändrade.
- CI-körningen verifierade 74 tester utan fel. Kvarstående varningar: oanvänd URL i `BackupManagementView.swift:166`, kod som aldrig körs i `PodcastStoreBackup.swift:192`, AppIntents-metadata utan AppIntents-beroende samt orienterings-/launch-konfiguration. Dessa ska granskas utan att dölja varningarna.
- Fortfarande öppet: fysisk iPhone-kontroll av omslagsladdning, scroll-/tryckrespons, automatisk bakgrundsnedladdning, notiser och full regression mot build 49.


## Verifiering – 11 december 2026 (build 75, avgränsade HomeView-frågor)

- GitHub Actions-run 48670722283 slutfördes med `success` på commit `e51b483979e43d66c93ecbd1445b3e9df1afc4ef`.
- Simulatorbygge, enhetstester, arkivering, unsigned IPA-paketering och artefaktuppladdning passerade.
- Artefakt: `Poddy-1.3-build75-unsigned`, ID 16468345277, storlek 36 877 822 byte, SHA-256 `f1d537f46695ff930c35b9893c489f49b15778503daa3e756994455809d5c86d`. CI-artefakt; inte praktiskt testad eller användargodkänd IPA.
- HomeView använder separata SwiftData-frågor för Inkorg och aktiva avsnitt i stället för att läsa hela avsnittsarkivet för dessa vyer. Kö-uppslag bygger nu på den begränsade mängden aktiva avsnitt.
- En tidigare kompileringsmiss med dubbla omvända snedstreck i två sorteringsnycklar rättades i commiten ovan; den slutliga källan kompilerar.
- Fysisk iPhone-verifiering av scroll-/tryckrespons, omslagsstabilitet och faktisk bakgrundsnedladdning återstår. Grön CI bekräftar inte dessa beteenden.


## Verifiering – 11 december 2026 (build 75, bildavkodning i bakgrundsuppgift)

- GitHub Actions-run 48725283059 slutfördes med `success` på commit `93027c2f9898ae440aa473f02124a84ebe37dd32`.
- Simulatorbygge, samtliga enhetstester, arkivering, unsigned IPA-paketering och artefaktuppladdning passerade.
- Enhetstester: 74 tester, 0 fel.
- Artefakt: `Poddy-1.3-build75-unsigned`, ID 16493270085, storlek 36 877 839 byte, SHA-256 `670efa8212ece171338854bdfd56b9a144fb7eeec055daaf89e4a03fb82b8605`. CI-artefakt; inte praktiskt testad eller användargodkänd IPA.
- Podcastomslagets bildavkodning flyttades från vyernas laddningsflöde till en separat bakgrundsuppgift. Avsikten är att minska CPU-arbete på huvudtråden när flera omslag laddas.
- Detta är en kod- och byggverifiering, inte ett bevis på att omslagen är stabila eller att scroll-/trycklagg är löst på fysisk iPhone.
- Kvar: fysisk kontroll av omslagsstabilitet, scroll-/tryckrespons, faktisk automatisk bakgrundsnedladdning och full regression mot build 49.
- Kvarstående byggvarningar: oanvänd URL i `BackupManagementView.swift:166`, kod som aldrig körs i `PodcastStoreBackup.swift:192`, AppIntents-metadata utan AppIntents-beroende samt orienterings-/launch-konfigurationsvarningar.
