# Poddy – färdigställandeplan

Arbetsordning för att färdigställa funktionalitet, design och ett samlat testbygge.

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
- [ ] Inställningar per podcast med möjlighet att åsidosätta standard.
- [ ] Följ nya avsnitt och notiser: av/på.
- [x] Fäst podcast högst upp.
- [x] Separat sortering för Current och All.
- [ ] Nedladdning: standard, automatiskt eller manuellt.
- [ ] Automatisk radering och avsnittsgräns.
- [ ] Hoppa över promos och repriser.
- [ ] Hoppa över intro/outro med individuella tidsinställningar.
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
- [ ] Intro/outro-inställningar används av spelaren.

## 5. Design och användarupplevelse
- [ ] Gå igenom samtliga vyer mot godkänd Poddy-design (pågår; komplett designgranskning återstår).
- [ ] Modern, ljus och ren Apple-känsla.
- [ ] Konsekvent typografi, avstånd, ikoner och komponenter.
- [ ] Stabil laddning av podcastomslag och bilder.
- [ ] Tydlig visuell skillnad mellan Inkorgen, Current och All.
- [x] Global inställningsingång och OPML-hantering; återstående podcastspecifika inställningar och nedladdningsregler är fortsatt öppna.
- [x] Minispelaren kan svepas nedåt för att döljas.
- [ ] iPhone-genomgång följd av iPad-anpassning.

## 6. Kvalitetssäkring och testbygge
- [x] Gamla automatiska Inbox-val rensas vid nästa feeduppdatering.
- [ ] Datamodell och säker migrering av befintliga poster.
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
