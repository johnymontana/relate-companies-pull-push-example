// Q1. Chokepoints — suppliers that the most core companies (the seed and
//     its direct competitors) all depend on.
MATCH (:Organization {name: $seed})-[:HAS_COMPETITOR*0..1]->(c:Organization)
WITH collect(DISTINCT c) AS core
UNWIND core AS c
MATCH (c)-[:HAS_SUPPLIER]->(s:Organization)
WHERE NOT s IN core
WITH s, count(DISTINCT c) AS coreCustomers, collect(DISTINCT c.name) AS customers
RETURN s.name AS chokepoint, coreCustomers, customers[..5] AS sampleCustomers
ORDER BY coreCustomers DESC, chokepoint LIMIT 10;

// Q2. Hidden dependencies — companies the seed does NOT buy from directly,
//     but that many of its suppliers do (tier-2 exposure).
MATCH (n:Organization {name: $seed})-[:HAS_SUPPLIER]->(t1:Organization)-[:HAS_SUPPLIER]->(t2:Organization)
WHERE t2 <> n AND NOT EXISTS { (n)-[:HAS_SUPPLIER]->(t2) }
WITH t2, collect(DISTINCT t1.name) AS via
RETURN t2.name AS hiddenDependency, size(via) AS viaSuppliers, via[..4] AS sampleVia
ORDER BY viaSuppliers DESC, hiddenDependency LIMIT 10;

// Q3. Frenemies — rivals of the seed that it also buys from, sells to, or
//     partners with.
MATCH (n:Organization {name: $seed})-[:HAS_COMPETITOR]->(rival:Organization)
MATCH (n)-[r:HAS_SUPPLIER|HAS_CUSTOMER|HAS_PARTNER]->(rival)
WITH rival, collect(DISTINCT type(r)) AS alsoIs
RETURN rival.name AS rival, alsoIs
ORDER BY size(alsoIs) DESC, rival;

// Q4. Supply-chain overlap — which rival shares the most suppliers with the seed?
MATCH (n:Organization {name: $seed})-[:HAS_SUPPLIER]->(s:Organization)<-[:HAS_SUPPLIER]-(rival:Organization)
WHERE EXISTS { (n)-[:HAS_COMPETITOR]->(rival) }
WITH n, rival, count(DISTINCT s) AS shared
WITH rival, shared,
     COUNT { (n)-[:HAS_SUPPLIER]->() } AS mine,
     COUNT { (rival)-[:HAS_SUPPLIER]->() } AS theirs
RETURN rival.name AS rival, shared, round(1.0 * shared / (mine + theirs - shared), 3) AS jaccard
ORDER BY shared DESC LIMIT 10;

// Q5. Geographic exposure — where the seed's direct suppliers are headquartered.
MATCH (:Organization {name: $seed})-[:HAS_SUPPLIER]->(s:Organization)
MATCH (s)-[ic:IN_CITY]->(:City)-[:IN_COUNTRY]->(k:Country)
WHERE ic.isPrimary
RETURN k.name AS country, count(DISTINCT s) AS suppliers
ORDER BY suppliers DESC, country LIMIT 8
