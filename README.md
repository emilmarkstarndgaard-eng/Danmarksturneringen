# Danmarksturneringen 2026/2027

[Officielle resultater](https://dkt.pistolkomiteen.dk/) · [Turneringsadministration](https://dkt.pistolkomiteen.dk/runde3-admin.html)

Den offentlige adresse åbner sæsonoversigten med holdstillinger, kampe og individuelle resultater. **Adminlogin** på resultatsiden åbner administrationssiden. Foreningerne bruger deres eksisterende personlige indberetningslink.

## Behandl en runde

1. Log ind med den godkendte turneringskonto. Vælg disciplin og runde, og klik **Vis runde**.
2. Gennemgå **Mangler**, **Kladder**, **Hold** og **Foreninger**. I foreningsvisningen kan du kontrollere holdkort og godkende en forenings kladder samlet.
3. Godkend resultaterne. Det låser resultaterne for foreningen. Brug **Forhåndsvis runde** til at kontrollere kampene og listerne.
4. Klik **Offentliggør runde**, og kontrollér disciplin og runde i dialogen. Publiceringen gør resultaterne synlige på den offentlige adresse. Manglende resultater får kun et nul, hvis en administrator registrerer det.
5. Under **PDF / Gem sæt** kan du udskrive én rapport eller hente det samlede sæt som ZIP. Rapporterne bruger offentliggjorte resultater.

## Tilføj en reserve

Vælg en disciplin og den runde, hvor reserven skal kunne bruges. Klik **Tilføj reserve**, vælg holdet og vælg derefter en eksisterende skytte fra foreningen eller opret en ny med fuldt navn og klasse. Reserven kommer på holdkortet fra den valgte runde og resten af sæsonen. Allerede offentliggjorte runder kan ikke vælges som start.

## Overdragelse

Ejeren kan vælge **Turneringsadgang** i admin og tildele adgang til en mailadresse. Personen opretter sig med den adresse, bekræfter sin mail og logger derefter ind fra resultatsiden. Tildelte konti kan behandle turneringen, og ejeren kan fjerne deres adgang fra samme panel. Overførsel af selve ejerrollen håndteres af projektets Supabase-ansvarlige.

Login bevares ved genindlæsning i samme browserfane. Brug **Log ud** på en delt computer. Stien `runde3-admin.html` er adgangsvejen for både nye og eksisterende adminlinks og bruges på tværs af runder.

## Teknisk oversigt

| Fil | Funktion |
| --- | --- |
| `index.html` | Indgang til den offentlige oversigt eller til foreningsindberetning via personligt link |
| `resultater.html` | Offentlig sæsonoversigt med offentliggjorte resultater fra `hent_resultater` |
| `runde3-admin.html` | Login, behandling af indberetninger og PDF-eksport |
| `runde3-live.html` | Særskilt rundeside og skærmvisning til eksisterende links |
| `forening.html` | Indberetning med foreningslink |
| `config.js` | Supabase-projektets adresse og offentlige klientnøgle |

Sitet er statisk og bruger Supabase til data og adgangskontrol. Foreningsnøgler, servernøgler og lokale dataeksporter hører til uden for det offentlige repository.
