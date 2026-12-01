# Relate pull / push demo: the Nvidia supply-chain ecosystem

Pull a subgraph out of the hosted `companies2` Neo4j database into an embedded
[Relate](https://relatedb.ai) store, analyze and enrich it locally, then push
the result into a Neo4j instance running in Docker.

```
demo.neo4jlabs.com/companies2 ──relate pull──▶ nvidia.rl ──relate push──▶ Neo4j in Docker
      (568k nodes)                        (analyze + enrich)              (localhost:7474)
```

Tested with Relate v1.5.0 and `neo4j:2026.10.2-community`. The write-up is at
<https://lyonwj.com/blog/relate-pull-push-agents>.

## Files

| File | Purpose |
|------|---------|
| `demo.env` | Source credentials (`companies2` / `companies2`) |
| `local.env` | Target credentials (Docker Neo4j) |
| `docker-compose.yml` | The local Neo4j push target |
| `cypher/00-target-schema.cypher` | Uniqueness constraints for the target |
| `cypher/01-pull.cypher` | The subgraph shape to pull |
| `cypher/02-analyze.cypher` | Five read-only analysis queries |
| `cypher/03-enrich.cypher` | Writes the findings back into the local graph |
| `cypher/04-pull-exposure.cypher` | Push-back: a smaller pull from the Docker Neo4j |
| `cypher/05-enrich-exposure.cypher` | Push-back: country exposure |
| `cypher/06-simulate-teammate-edit.cypher` | Push-back: an edit on the target, to test update policies |

The two env files are committed because they hold throwaway credentials: the
public demo login and the password of a container bound to localhost. Keep real
credentials out of git.

## 1. Pull the subgraph

```bash
relate pull --from demo.env --query cypher/01-pull.cypher --param seed=Nvidia --database ./nvidia.rl
```

Three statements run in one pull: Nvidia and its 18 direct competitors with all
their suppliers, customers, partners and competitors; every commercial
relationship between those companies; and the cities and countries of the
primary offices of the core companies and their suppliers.

```
pulled 3928 new / 3074 reused nodes, 58384 new / 5002 reused rels (+ 0 constraints, 3 indexes; 17 schema skipped) to ./nvidia.rl
```

About 8 seconds. Change `seed=` to pull a different company's ecosystem.

```bash
relate info --database ./nvidia.rl
relate query -d ./nvidia.rl "MATCH (n) RETURN labels(n) AS label, count(*) AS n ORDER BY n DESC"
relate clone ./nvidia.rl ./nvidia-raw.rl      # keep an untouched copy of the pull
```

## 2. Analyze locally

```bash
relate query -d ./nvidia.rl --param seed=Nvidia < cypher/02-analyze.cypher
```

| Query | Question | Top answers |
|-------|----------|-------------|
| Q1 Chokepoints | Which suppliers do the most core companies share? | Micron Technology (11 of 19), Corning (9), SK Hynix and Taiwan Semiconductor (8) |
| Q2 Hidden dependencies | Who does Nvidia not buy from, but its suppliers do? | Applied Materials, Nokia and Sun Microsystems (via 7 suppliers each) |
| Q3 Frenemies | Which rivals are also suppliers, customers or partners? | Dell is all three; 12 of 18 rivals are at least one |
| Q4 Supply overlap | Which rival shares the most suppliers? | AMD (28 shared), Intel (27) |
| Q5 Geography | Where do Nvidia's suppliers have primary offices? | United States (70), United Kingdom (14), Taiwan (10) |

Two things about the data. The source caps each company at 100 relationships of
a type (209 organizations have exactly 100 suppliers and none have more), so
counts for the largest companies are truncated. And a company can have several
"primary" offices, so it can count toward several countries.

## 3. Enrich the local graph

```bash
relate query -d ./nvidia.rl --param seed=Nvidia < cypher/03-enrich.cypher
```

This adds:

- uniqueness constraints on `Organization.uri`, `City.id`, `Country.uri` (push takes its merge keys from these)
- `ecosystem` and `ecosystemRole` (`seed` / `competitor`) on the 19 core companies
- `coreCustomerCount` and `isChokepoint` on 681 of their suppliers
- 115 `SHARES_SUPPLIERS_WITH {shared, jaccard}` relationships between core companies
- 43 `INDIRECTLY_DEPENDS_ON {viaCount, via}` relationships from Nvidia to its tier-2 dependencies

Every derived relationship also carries `derivedBy: 'relate-example'` and a
`derivedOn` date, so it can be found and removed later.

## 4. Start Neo4j in Docker

```bash
docker compose up -d --wait
docker exec -i companies-local cypher-shell -u neo4j -p relate-demo-pw < cypher/00-target-schema.cypher
```

## 5. Push

```bash
relate push --to local.env --database ./nvidia.rl --dry-run     # plan only, nothing sent
relate push --to local.env --database ./nvidia.rl               # 62,470 rows in about 6 s
relate push --to local.env --database ./nvidia.rl               # again: 0 created, all updated
```

Scoped pushes send only part of the store:

```bash
# only the derived relationships and their end nodes
relate push --to local.env -d ./nvidia.rl --types SHARES_SUPPLIERS_WITH,INDIRECTLY_DEPENDS_ON

# only what a query returns (paths, so both end nodes come along)
relate push --to local.env -d ./nvidia.rl \
  --query 'MATCH p = (:Organization {name: "Nvidia"})-[:INDIRECTLY_DEPENDS_ON]->(:Organization) RETURN p'
```

## 6. Look at it in Neo4j

Open <http://localhost:7474> (user `neo4j`, password `relate-demo-pw`):

```cypher
MATCH p = (:Organization {name: 'Nvidia'})-[:INDIRECTLY_DEPENDS_ON]->(d)
RETURN p ORDER BY d.coreCustomerCount DESC LIMIT 25
```

## 7. Push the findings back

Steps 1 to 5 copy a piece of the shared graph into a new database. The other
way to finish is to leave the graph where it is and send back only what was
learned. The public demo server is not ours to write to, so this uses the
Docker Neo4j from step 5 as a stand-in for a database other people use.

```bash
# a smaller pull, filtered on a property that step 3 wrote
relate pull --from local.env --query cypher/04-pull-exposure.cypher --database ./exposure.rl

# stand in for a teammate: edit Nvidia on the target while we work on the copy
docker exec -i companies-local cypher-shell -u neo4j -p relate-demo-pw < cypher/06-simulate-teammate-edit.cypher

# add SOURCES_FROM relationships and a chokepointSuppliers score per country
relate query -d ./exposure.rl < cypher/05-enrich-exposure.cypher

# send back the new relationship type; update Country nodes, leave Organization nodes alone
relate push --to local.env --database ./exposure.rl --types SOURCES_FROM --nodes-update Organization=skip --dry-run
relate push --to local.env --database ./exposure.rl --types SOURCES_FROM --nodes-update Organization=skip
```

```
pulled 2792 new / 2158 reused nodes, 7031 new / 1101 reused rels (+ 3 constraints, 0 indexes; 0 schema skipped) to ./exposure.rl
pushed 627 rows in 2 statements (298576 bytes) in 147 ms
```

The push creates 548 relationships and updates 79 `Country` nodes. The 18
`Organization` nodes at the other end are skipped, so the teammate's edit to
Nvidia survives, and the other 3,831 nodes are never sent. This pull brings the
three constraints down with it, so no merge keys need to be declared.

Then in Neo4j:

```cypher
MATCH (c:Organization)-[e:SOURCES_FROM]->(:Country {name: 'Taiwan'})
RETURN c.name AS company, e.suppliers AS suppliers, e.share AS share
ORDER BY e.share DESC, company LIMIT 5
```

**Update policies.** A scoped push sends whole nodes, so `--nodes-update`
decides what happens to an end node that was edited on both sides. Each row
below is a separate push, with `06-simulate-teammate-edit.cypher` re-applied
first. `riskOwner` exists only on the target; `nbEmployees` is 42000 on the
target and 36000 in the local copy.

| `--nodes-update` | `riskOwner` | `nbEmployees` | New `Country` scores |
|------------------|-------------|---------------|----------------------|
| `add` (default) | kept | overwritten with 36000 | sent |
| `replace` | removed | overwritten with 36000 | sent |
| `skip` | kept | kept at 42000 | not sent |
| `Organization=skip` | kept | kept at 42000 | sent |

## Things to know

- **Whether constraints come down with a pull depends on the database's Cypher
  version.** `companies2` defaults to Cypher 5, where `SHOW CONSTRAINTS` reports
  the type `UNIQUENESS`. Relate skips those (the `pull skipped constraint`
  warnings). Under Cypher 25 the same constraints are reported as
  `NODE_PROPERTY_UNIQUENESS`, which Relate replays; that is what happens in
  step 7. `03-enrich.cypher` recreates the three it needs. Without them, push
  reports every label as unkeyed and skips it unless you pass
  `--merge-key Organization:uri` and so on.
- **Push does not create constraints or indexes on the target.** Without
  `00-target-schema.cypher` the step 5 push took 108 seconds instead of 6,
  because every `MERGE` is a label scan. The gap grows with the size of the
  target.
- **A push is not one transaction.** A failed batch fails the push, and the
  batches before it stay written.
- **Use the `neo4j+s://` URI for the source.** Relate talks to the HTTP Query
  API, and resolves `neo4j+s://demo.neo4jlabs.com:7687` to
  `https://demo.neo4jlabs.com:7473`. A plain `neo4j://` URI resolves to
  unencrypted HTTP, which needs `--allow-plaintext` for a remote host.
- **Relate 1.3.0 had two problems that 1.5.0 does not.** The whole-store push
  needed `RELATE_EXPRESSION_MEMORY_LIMIT=1gb`, and a zoned `DATETIME` property
  made a push fail with HTTP 400.

## How pull and push work

Both are one-shot copy commands over Neo4j's HTTP Query API. Pull copies
whatever graph elements a Cypher query returns into an empty local store. Push
turns the local store into batched `MERGE` statements keyed on your uniqueness
constraints. Nothing syncs afterwards.

Everything here was checked on Relate v1.5.0 with real runs, dry runs and small
throwaway stores, except `--updated-at`, which is described from the help text.

### Pull

**Connection.** `--from` is an env file with `NEO4J_URI`, `NEO4J_USERNAME`,
`NEO4J_PASSWORD` and optional `NEO4J_DATABASE`.

**Rules for the pull query.** The query runs on the remote server, so it is the
remote's Cypher dialect.

- Every `RETURN` item must be a node, relationship or path. Any scalar or
  aggregate is rejected, even alongside a node: `RETURN o, o.name` fails with
  `rejected item: o.name`.
- Anything is allowed before the `RETURN`: aggregation, `UNWIND`,
  `OPTIONAL MATCH`, parameters via `--param`.
- `--query` takes inline Cypher, a file, or stdin. A `;`-separated list runs as
  one pull.
- A relationship is only stored if both its end nodes are also returned
  somewhere in the same pull. `RETURN r` on its own into an empty store pulls
  0 nodes and 0 relationships, with no error. Return paths, or return the nodes
  in an earlier statement, as `01-pull.cypher` does.

**What lands locally.**

- Nodes arrive whole: all labels and all properties, with their types. You
  cannot project a subset of properties.
- Each node and relationship is stored once, however many times the statements
  return it.
- The remote element ID is not kept. Local nodes get new IDs and no tracking
  property.
- The destination must be empty. A second pull into the same store fails with
  `pull writes into an empty database only`.
- RANGE indexes come across. Fulltext and vector indexes are skipped with a
  warning.

### Push

**Configuration** is all on the command line, plus the same env-file format
for `--to`.

| Flag | What it controls |
|------|------------------|
| `--query` / `--labels` / `--types` | Scope. At most one; none means the whole store. |
| `--merge-key Label:prop[,prop]` | Override or supply a node key |
| `--rel-key TYPE:prop[,prop]` | Supply a relationship key |
| `--rel-mode keyed\|structural\|create` | How relationships are matched |
| `--nodes-update` / `--rels-update` | `add` (default), `replace`, `skip`; global or per label/type |
| `--unkeyed-labels skip\|create` | What to do with labels that have no key |
| `--updated-at prop` | Skip rows where the remote copy is newer |
| `--batch-size` | Rows per statement, default 5000 |
| `--dry-run`, `--json` | Print the plan, with the statement shapes, without sending |

**Where the merge keys come from.** Push reads the local store's uniqueness and
key constraints. `Organization.uri IS UNIQUE` produces:

```cypher
UNWIND $rows AS row MERGE (n:`Organization` {`uri`: row.key.`uri`}) SET n += row.props
```

- A composite constraint gives a composite key
  (`MERGE (n:Flight {carrier: …, number: …})`).
- A label with no constraint is reported as `(unkeyed)` and skipped, never
  guessed. Relationships touching it are skipped too.
- `--merge-key` overrides the constraint. `--unkeyed-labels create` switches to
  a plain `CREATE`, which duplicates on re-push.
- If any node in scope lacks its key property, the push fails before sending
  anything.
- A node with several labels merges on one keyed label and sets the others. In
  a test, `Person:Employee` merged on `Employee.empNo`, not `Person.id`, so
  check the dry run for multi-label nodes.

**Relationships.** Each one matches its two end nodes by their keys, then
merges:

```cypher
UNWIND $rows AS row
MATCH (a:`Organization` {`uri`: row.start.`uri`})
MATCH (b:`Organization` {`uri`: row.end.`uri`})
MERGE (a)-[r:`HAS_SUPPLIER`]->(b) SET r += row.props
```

With no relationship key, that means one relationship of a type in each
direction between a given pair, so parallel relationships of the same type
collapse into one. Use `--rel-key` if you have them.

**Update policies.**

- `add` runs `SET += props`, which keeps properties that exist only on the
  remote and overwrites the ones both sides have.
- `replace` runs `SET = props`, which also removes remote-only properties.
- `skip` only creates what is missing; existing nodes are not written.

No node or relationship is ever deleted remotely.

**Scope rules.**

- `--types` brings both end nodes along.
- `--labels` sends those nodes and the relationships between them.
  Relationships leaving the set are reported as `(dangling)` and skipped.
- `--query` runs on the local store and follows the same rule as pull: graph
  elements only, and a bare `RETURN r` is dangling.

**The report.** A real push reads the remote's existing keys first, so the
table shows created versus updated per label and type. A dry run does not
contact the remote, so it reports everything as "created" and cannot show what
would be overwritten.

**Round-tripping.** Keys are business properties, not element IDs, so a
pull-then-push round trip finds the same node again only for labels that have a
unique property.

## Reset

```bash
docker compose down -v
rm -f nvidia.rl nvidia-raw.rl exposure.rl
```
