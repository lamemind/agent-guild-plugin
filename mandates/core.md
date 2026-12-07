# Mandate — i field del core

<!--
Un titolo di secondo livello per field, con questi nomi. Vale per il mandate di ogni role.
Ogni path del mandate parte dalla seat della position che lo scrive; nel mandate dell'umano,
dalla cartella che contiene il file del mandate.
Un field è presente quando sotto il suo titolo c'è almeno una riga di contenuto: non vuota,
non un commento, non l'header di una tabella. Il commento sotto ogni titolo dice cosa
ci va; nel mandate lo sostituisci col contenuto.
La parte del role aggiunge i suoi field, e può chiedere sotto un field di questo file una
tabella con certe colonne. Il controllo dei field lo fa check-mandate.py.
-->

## Intent

<!-- Il perché e lo stato desiderato, non i passi. Può stare in una riga. -->

## Scope

<!-- Ciò che il lavoro può toccare: cartelle, sistemi, risorse. -->

## Out of scope

<!-- Ciò che il lavoro non tocca. Ciò che non è dichiarato fuori verrà toccato. -->

## Targets

| Target | Path | Relation |
| --- | --- | --- |
<!-- Una riga per ogni progetto su cui la position lavora. Path: la cartella del progetto. Relation: read, act, operate o mandate, anche più di uno separati da virgole; read è compreso negli altri tre. read: legge i file ed esegue comandi di lettura. act: scrive file e li committa, senza la configurazione del progetto e senza eseguirne il codice. operate: lavora con le istruzioni e le impostazioni del progetto nel contesto e ne esegue il codice, solo se concesso in modo esplicito. mandate: affida il lavoro a un'altra position. Su un progetto che la tabella non nomina la position non lavora. Il mandate di un child nomina anche il materiale che il child legge, con read: un path dentro un target del parent o nella sua seat. -->

## Root

<!-- La seat, cioè la cartella che contiene lo structure file, e la root, cioè la seat stessa oppure una sua sottocartella. La seat sta dentro un target, fuori da tutti i target oppure li contiene. Con un target solo: «default», cioè la seat al top level del target e la root dello structure file di default del role. Chi lancia un role scrive qui il path dello structure file del child, lo stesso del field structure della sua position. Con la seat dentro un target, la cella di quel target in Targets contiene act oppure operate. -->

## Acceptance criteria

<!-- Ognuno verificabile da un comando o da un agente cieco. Un criterio che solo chi fa il lavoro può giudicare non è un criterio. -->

## Budget

<!-- Ciò che il lavoro può spendere: il tempo di session, e ogni altra risorsa che consuma. -->

## Delegated authority

<!-- Le azioni permesse senza chiedere. Ciò che non è elencato richiede escalation. -->

## Irreversible

<!-- Le azioni a senso unico di questi target, oltre a quelle del core: cancellare dati, pubblicare fuori dai target del mandate e dalla seat, spendere oltre il budget. Nessuna si fa senza l'umano. Se non ce ne sono altre: «nessuna oltre quelle del core». -->

## Escalation conditions

<!-- I fatti che portano una question al parent. -->

## Kill criteria

<!-- I segnali che fermano il lavoro, scritti prima di cominciare. -->

## Harness

<!-- Il path dell'harness del progetto, oppure «none». -->

## Position wiring

<!-- I plugin abilitati per questa position, uno per riga nella forma <plugin>@<marketplace>, oppure «none». Un plugin che il field non elenca non arriva alla session, nemmeno quando lo abilita un target o chi avvia la session. -->
