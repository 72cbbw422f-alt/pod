# Poddy – färdigställandeplan

Arbetsordning för att färdigställa funktionalitet, design och ett samlat testbygge.

## 1. Podcastarkiv: All och Current
- [ ] All visar hela avsnittsarkivet.
- [ ] Oaktiverade äldre avsnitt visas nedtonade.
- [ ] Current visar avsnitt som användaren aktivt valt.
- [ ] Plus lägger avsnittet i Current och Inkorgen samt startar nedladdning.
- [ ] Nya avsnitt från prenumererade poddar aktiveras automatiskt enligt podcastens inställningar.
- [ ] Äldre arkivavsnitt aktiveras aldrig automatiskt.
- [ ] Uppdateringar får inte skapa dubbletter eller återaktivera arkivavsnitt.

## 2. Inställningar – globalt och per podcast
- [ ] Globala standardinställningar.
- [ ] Inställningar per podcast med möjlighet att åsidosätta standard.
- [ ] Följ nya avsnitt och notiser: av/på.
- [ ] Fäst podcast högst upp.
- [ ] Separat sortering för Current och All.
- [ ] Nedladdning: standard, automatiskt eller manuellt.
- [ ] Automatisk radering och avsnittsgräns.
- [ ] Hoppa över promos och repriser.
- [ ] Hoppa över intro/outro med individuella tidsinställningar.
- [ ] Välj målspellistor: Inkorgen, Queue och Ej påbörjade.

## 3. Inkorgen
- [ ] Nya avsnitt från följda poddar hamnar automatiskt i Inkorgen.
- [ ] Automatisk nedladdning styrs av podcastens inställning.
- [ ] Arkivavsnitt hamnar inte i Inkorgen utan aktivt val.
- [ ] Manuellt valda avsnitt hamnar i Inkorgen och Current.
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
- [ ] Gå igenom samtliga vyer mot godkänd Poddy-design.
- [ ] Modern, ljus och ren Apple-känsla.
- [ ] Konsekvent typografi, avstånd, ikoner och komponenter.
- [ ] Stabil laddning av podcastomslag och bilder.
- [ ] Tydlig visuell skillnad mellan Inkorgen, Current och All.
- [ ] Genomarbetad Overcast-inspirerad inställningsstruktur.
- [ ] Minispelaren ska kunna hanteras med fingret.
- [ ] iPhone-genomgång följd av iPad-anpassning.

## 6. Kvalitetssäkring och testbygge
- [ ] Rensa gamla och motstridiga beteenden.
- [ ] Datamodell och säker migrering av befintliga poster.
- [ ] Tester för prenumeration, uppdatering, urval, nedladdning och spellistor.
- [ ] Tester för globala och individuella inställningar.
- [ ] Felhantering för saknade eller trasiga ljudfiler.
- [ ] Prestanda, laddningstider och bildhämtning.
- [ ] Slutlig genomgång av hela appen.
- [ ] Bygg testversion och genomför ett samlat praktiskt test.

## Grundregler
1. Prenumeration hämtar hela arkivet men aktiverar inte äldre avsnitt.
2. Nya publicerade avsnitt kan automatiskt hamna i Inkorgen och laddas ner enligt podcastens inställningar.
3. Plus på ett arkivavsnitt lägger det i Current och Inkorgen och startar nedladdning.
4. En podcastinställning kan åsidosätta den globala standardinställningen.
5. Ingen funktion får skapa dubbletter eller radera arkivposten när ett avsnitt tas bort från en lista.
