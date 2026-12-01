// X1. Country exposure: how many of each core company's direct suppliers
//     are headquartered in each country, and what share of its supply base that is.
MATCH (c:Organization)-[:HAS_SUPPLIER]->(s:Organization)-[ic:IN_CITY]->(:City)-[:IN_COUNTRY]->(k:Country)
WHERE c.ecosystemRole IS NOT NULL AND ic.isPrimary
WITH c, k, count(DISTINCT s) AS suppliers
WITH c, k, suppliers, COUNT { (c)-[:HAS_SUPPLIER]->() } AS total
MERGE (c)-[e:SOURCES_FROM]->(k)
SET e.suppliers = suppliers,
    e.share = round(1.0 * suppliers / total, 3);

// X2. How many chokepoint suppliers each country hosts.
MATCH (s:Organization)-[ic:IN_CITY]->(:City)-[:IN_COUNTRY]->(k:Country)
WHERE s.isChokepoint AND ic.isPrimary
WITH k, count(DISTINCT s) AS chokepoints
SET k.chokepointSuppliers = chokepoints
