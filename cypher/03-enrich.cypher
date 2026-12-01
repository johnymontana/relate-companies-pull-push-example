// Merge keys. `relate push` derives its MERGE keys from these constraints.
CREATE CONSTRAINT organization_uri IF NOT EXISTS FOR (o:Organization) REQUIRE o.uri IS UNIQUE;
CREATE CONSTRAINT city_id IF NOT EXISTS FOR (c:City) REQUIRE c.id IS UNIQUE;
CREATE CONSTRAINT country_uri IF NOT EXISTS FOR (c:Country) REQUIRE c.uri IS UNIQUE;

// E1. Tag the core: the seed and its direct competitors.
MATCH (seed:Organization {name: $seed})-[:HAS_COMPETITOR*0..1]->(o:Organization)
SET o.ecosystem = $seed,
    o.ecosystemRole = CASE WHEN o = seed THEN 'seed' ELSE 'competitor' END;

// E2. Chokepoint score: how many core companies each outside supplier serves.
MATCH (c:Organization)-[:HAS_SUPPLIER]->(s:Organization)
WHERE c.ecosystemRole IS NOT NULL AND s.ecosystemRole IS NULL
WITH s, count(DISTINCT c) AS coreCustomers
SET s.coreCustomerCount = coreCustomers,
    s.isChokepoint = coreCustomers >= 6;

// E3. Supply-chain overlap between every pair of core companies.
MATCH (a:Organization)-[:HAS_SUPPLIER]->(s:Organization)<-[:HAS_SUPPLIER]-(b:Organization)
WHERE a.ecosystemRole IS NOT NULL AND b.ecosystemRole IS NOT NULL AND a.uri < b.uri
WITH a, b, count(DISTINCT s) AS shared
WITH a, b, shared,
     COUNT { (a)-[:HAS_SUPPLIER]->() } AS na,
     COUNT { (b)-[:HAS_SUPPLIER]->() } AS nb
MERGE (a)-[r:SHARES_SUPPLIERS_WITH]->(b)
SET r.shared = shared,
    r.jaccard = round(1.0 * shared / (na + nb - shared), 3),
    r.derivedBy = 'relate-example', r.derivedOn = date();

// E4. Hidden tier-2 dependencies of the seed, with the suppliers they run through.
MATCH (n:Organization {name: $seed})-[:HAS_SUPPLIER]->(t1:Organization)-[:HAS_SUPPLIER]->(t2:Organization)
WHERE t2 <> n AND NOT EXISTS { (n)-[:HAS_SUPPLIER]->(t2) }
WITH n, t2, collect(DISTINCT t1.name) AS via
WHERE size(via) >= 4
MERGE (n)-[r:INDIRECTLY_DEPENDS_ON]->(t2)
SET r.viaCount = size(via), r.via = via,
    r.derivedBy = 'relate-example', r.derivedOn = date()
