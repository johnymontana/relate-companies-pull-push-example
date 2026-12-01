// Run once on the push target. `relate push` MERGEs on these keys; without
// the backing indexes every MERGE is a label scan (minutes instead of seconds).
CREATE CONSTRAINT organization_uri IF NOT EXISTS FOR (o:Organization) REQUIRE o.uri IS UNIQUE;
CREATE CONSTRAINT city_id IF NOT EXISTS FOR (c:City) REQUIRE c.id IS UNIQUE;
CREATE CONSTRAINT country_uri IF NOT EXISTS FOR (c:Country) REQUIRE c.uri IS UNIQUE;
