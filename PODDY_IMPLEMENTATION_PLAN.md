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
- [x] Redaktionella ytor och manuellt kuraterade tips tas bort helt. Upptäck bygger på automatiska podcastkällor, topplistor, nyheter och genrebaserade kategorier.
- [ ] Förinställda smarta listor i Overcast-stil: Påbörjade, Nedladdat, Pågående och Stjärnmärkta, med innehåll som härleds från avsnittens verkliga status.
- [ ] Podcastdetaljens omslag, metadata och avsnittslista justeras mot Overcast-referensen.
- [ ] Inkorg, bibliotek och kö får samma varma, luftiga Studio Edition-form med tydlig orange signaturfärg.
- [ ] Modern, ljus och ren Apple-känsla.
- [ ] Konsekvent typografi, avstånd, ikoner och komponenter.
- [x] Egna SwiftUI-vektorillustrationer för samtliga 12 kategorier i Upptäck (kodad; byggverifiering återstår).\n- [ ] Stabil laddning av podcastomslag och bilder.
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
1. Upptäck: varmvit, dynamisk startsida med sök, automatiskt uppdaterade topplistor, nya poddar och automatiskt hämtade genrekategorier.
2. Podcastdetalj: omslag och metadata överst, kort beskrivning med Läs mer, därefter avsnittslista med tydliga uppspelnings- och köåtgärder.
3. Inkorg: stor rubrik och antal, lugnt tomtillstånd med förklarande text.
4. Bibliotek/Home-inspiration: mörk referens med smarta listor som Påbörjade, Downloaded, In Progress och Starred samt Current/All-växling. Översätts till Poddys ljusa varma formspråk, inte till mörk färgpalett.
5. Samlad Poddy-presentation: huvudritningen för hela appens visuella uttryck. Varmvit/krämfärgad bas, orange signaturfärg, stora rundade omslag, tydlig typografi, separat mörk spelare. Huvudnavigationen har fyra flikar: Inkorg, Upptäck, Bibliotek och Kö. Spelarvyn är en egen skärm, inte en flik.

Viktiga beteendekrav:
- Minispelaren ska ligga högst upp i innehållsytan och aldrig täcka bottennavigationen.
- Avsnittsmenyn ska expandera inline direkt under valt avsnitt (inte vara en fristående popup); endast ett avsnitt expanderat åt gången.
- Podcastbeskrivningen ska vara kort i standardläge med Läs mer.
- Smarta standardlistor ska vara dynamiska och baseras på status/nedladdning/progress/stjärnmärkning, inte statiska exempel.
- Upptäck ska vara helt källdrivet och automatiskt uppdaterat; inga redaktionella eller manuellt kuraterade innehållsytor.
- Huvudnavigationen ska följa originalpresentationens fyra flikar: Inkorg, Upptäck, Bibliotek, Kö. Ingen separat Hem- eller Mer-flik i huvudnavigationen.


## Designavgränsning – uttryckligen INTE Poddy (2 december 2026)
Användaren har visat en Dribbble-referens med tre iPhone-skärmar (Content / orange discovery / Library) och uttryckligen markerat att detta inte är önskad riktning.
- Använd INTE den sterila, experimentella Dribbble-stilen med stora tomma ytor, asymmetrisk redaktionell layout eller dess grå/vita/orange färgsättning som övergripande designsystem.
- Den bilden är en negativ referens/exkludering, inte en designinspiration att efterlikna.
- Fortsätt följa den tidigare godkända Poddy-presentationen: varmvit/krämfärgad bas, orange signaturfärg, tydlig lättläst typografi, rundade podcastomslag och innehållskort, luftig men informationsrik layout, tydliga flikar Inkorg/Upptäck/Bibliotek/Kö samt separat mörk uppspelningsvy.
- Upptäck ska följa Poddys ljusa, varma formspråk men innehållet ska hämtas automatiskt från podcastkällor. Ingen hero med manuellt innehåll, inga redaktionella tips eller manuellt kuraterade listor.


## Arbetsläge – funktionell färdigställning inför build 28
Användarens senaste prioritering är att få med så mycket som möjligt av den planerade funktionaliteten i samma bygge. Fortsätt därför med både funktioner, teknisk kvalitet och den godkända visuella riktningen. Prioritera fungerande flöden framför kosmetiska deljusteringar. Skjut endast upp sådant som kräver separat enhetstestning eller där implementationen riskerar uppspelning, befintliga data eller stabilitet. Inga funktioner som inte uttryckligen efterfrågats får läggas till.


## Innehållsprincip – automatiskt och utan redaktionellt arbete
- Redaktionellt innehåll, Poddys utvalda, manuella tipsartiklar och manuellt kuraterade listor ingår inte i produkten.
- Upptäck ska fyllas av automatiska katalog- och RSS-källor: topplistor, nya poddar, sökresultat och genrebaserade kategorier.
- Uppdatering av katalogdata ska ske automatiskt med cache och rimliga intervall så att appen är snabb och inte hämtar samma data i onödan.
- Podcastens titel, beskrivning, omslag, avsnitt och publiceringsdatum ska hämtas från katalogen eller podcastens RSS-flöde när uppgifterna finns.
- Lokala användardata – prenumerationer, lyssningsstatus, sparade avsnitt, kö och nedladdningar – ska hanteras automatiskt av appen och senare kunna synkroniseras via Apples ekosystem.
- Undvik manuellt underhåll som kräver att användaren eller utvecklaren fyller på innehåll vecka för vecka.
