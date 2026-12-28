# Danmarksturneringen

- Foreningslogin og resultatindberetning ligger på `/forening/`.
- Nye brugere opretter deres konto på `/forening/opret-konto/` med den mailadresse, administrationen har givet adgang. Supabase håndterer kontoen og mailbekræftelsen via den eksisterende returadresse.
- Næste kontrol er en praktisk gennemgang af kontooprettelse, mailbekræftelse og efterfølgende login på produktionssiden.

## Pistolkomitéen · 28. december 2026

- Statisk portal under /portal/, /staevner/, /rangliste/ og /live/. Roden på dkt bevarer de gamle redirects. CNAME og Team Pistol er uændrede.
- Supabase-migrationen i migrations/20261228_events.sql er anvendt. Open Air er skjult og lukket. Behold begge felter slået fra indtil praktisk test og godkendelse.
- Administrér via /staevner/ med eksisterende login. Særskilt adgang pr. stævne i pistol_events.managers. Opret næste stævne i events og tildel manager i samme transaktion. Fælles klasser i classes. RLS uden direkte klientrettigheder. Kun pistol_portal giver adgang. Foreningslisten indeholder kun navne.
- Verificeret mail kræves før første tilmelding. Supabase PKCE kræver samme browser. Tjek SMTP, mailens engangslink og tilladte returadresser https://dkt.pistolkomiteen.dk/staevner/ og https://staevner.pistolkomiteen.dk/staevner/ uden at ændre fælles Site URL. Ingen testmail sendt.
- Nye værtsnavne kræver hosting med samme statiske filer, DNS og TLS. Servér roden fra index.html og alle mapper med uændrede stier. Kontrollér også .mjs som JavaScript. Aktivér domainsReady i portal/nav.js efter kontrol. Lad dkt beholde sit CNAME.
- Test med node --test tests/events.test.mjs og tests/events.sql i én transaktion med rollback. Typekontrol med tsc --allowJs --checkJs --noEmit --target es2022 --strict false portal/nav.js staevner/*.mjs. Ingen bundling.
- Test manuelt med kladde som administrator, derefter mailflow i isoleret testmiljø, mobil, CSV, PDF og foreningslogin. Offentlig åbning afventer godkendelse. Dubletter vurderes på navn og forening. Hold på tværs af kontaktpersoner vises med separat fælles gebyr. Ingen startlister eller resultater i denne fase.
