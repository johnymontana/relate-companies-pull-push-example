// "The core" = the seed company plus its direct competitors
// (a *0..1 hop keeps the seed itself in the set).

// 1. Ego network: every supplier / customer / partner / competitor of the core.
MATCH (:Organization {name: $seed})-[:HAS_COMPETITOR*0..1]->(o:Organization)
WITH DISTINCT o
MATCH p = (o)-[:HAS_SUPPLIER|HAS_CUSTOMER|HAS_PARTNER|HAS_COMPETITOR]->(:Organization)
RETURN p;

// 2. Close the network: every commercial relationship *between* the
//    companies pulled in step 1 (tier-2 supply chain, second-order rivalry).
MATCH (:Organization {name: $seed})-[:HAS_COMPETITOR*0..1]->(o:Organization)
WITH collect(DISTINCT o) AS core
UNWIND core AS o
MATCH (o)-[:HAS_SUPPLIER|HAS_CUSTOMER|HAS_PARTNER|HAS_COMPETITOR]->(x:Organization)
WITH core, collect(DISTINCT x) AS xs
UNWIND core + xs AS a
WITH collect(DISTINCT a) AS eco
UNWIND eco AS a
MATCH (a)-[r:HAS_SUPPLIER|HAS_CUSTOMER|HAS_PARTNER|HAS_COMPETITOR]->(b:Organization)
WHERE b IN eco
RETURN r;


// 3. Geography of the core and its supply base: the cities and countries of
//    their primary offices (a company can have several).
MATCH (:Organization {name: $seed})-[:HAS_COMPETITOR*0..1]->(o:Organization)
WITH collect(DISTINCT o) AS core
UNWIND core AS o
OPTIONAL MATCH (o)-[:HAS_SUPPLIER]->(s:Organization)
WITH core, collect(DISTINCT s) AS sup
UNWIND core + sup AS a
WITH DISTINCT a
MATCH p = (a)-[ic:IN_CITY]->(:City)-[:IN_COUNTRY]->(:Country)
WHERE ic.isPrimary
RETURN p
