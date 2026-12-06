Danmarksturneringen – resultatindberetning (proof of concept)
Statisk hjemmeside, der taler direkte med Supabase-databasen. Ingen server, ingen login: hver forening får et personligt link på formen

https://<brugernavn>.github.io/<repo>/#f=<nøgle>
Nøglen står efter # og sendes derfor ikke til GitHub's servere.

Filer
index.html – selve indberetningssiden (kræver foreningslink). Åbnes siden uden foreningslink, sendes man automatisk videre til resultater.html
resultater.html – offentlig resultatside (intet link nødvendigt)
config.js – Supabase-adresse og offentlig nøgle (Publishable / anon)
Vigtigt
Læg ALDRIG SQL-filerne (fx 11_data_2026_2027.sql) eller andre filer med skytternes navne i et offentligt repository.
Læg ALDRIG "secret" / "service_role"-nøglen i config.js.
Offentlig resultatside (resultater.html)
Upload resultater.html til samme repository som index.html. Den bruger den samme config.js. Siden ligger derefter på https://emilmarkstarndgaard-eng.github.io/Danmarksturneringen/resultater.html.

Siden viser kun godkendte resultater: stillinger, kampe, tællende skytter og individuelle lister pr. klasse.
Den kan ikke ændre noget. Den kalder kun databasefunktionen hent_resultater.
Kræver, at 20_resultatberegning.sql er kørt i Supabase.
