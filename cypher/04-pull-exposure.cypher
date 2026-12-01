// Round trip, step 1: pull from the Neo4j that step 5 pushed to.
// Only the core companies (tagged by 03-enrich.cypher), their direct
// suppliers, and the cities and countries of those suppliers' primary offices.
MATCH p = (c:Organization)-[:HAS_SUPPLIER]->(:Organization)
WHERE c.ecosystemRole IS NOT NULL
RETURN p;

MATCH (c:Organization)-[:HAS_SUPPLIER]->(s:Organization)
WHERE c.ecosystemRole IS NOT NULL
WITH DISTINCT s
MATCH p = (s)-[ic:IN_CITY]->(:City)-[:IN_COUNTRY]->(:Country)
WHERE ic.isPrimary
RETURN p
