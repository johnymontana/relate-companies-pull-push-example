# Relate pull / push demo: the Nvidia supply-chain ecosystem

Pull a subgraph out of the hosted `companies2` Neo4j database into an embedded
[Relate](https://relatedb.ai) store, analyse and enrich it locally, then push
the result into a Neo4j instance running in Docker.

```
demo.neo4jlabs.com/companies2 ──relate pull──▶ nvidia.rl ──relate push──▶ Neo4j in Docker
      (568k nodes)                        (analyse + enrich)              (localhost:7474)
```

Tested with Relate v1.3.0 and `neo4j:2026.10.2-community`.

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
| `cypher/04-pull-exposure.cypher` | Round trip: a smaller pull from the Docker Neo4j |
| `cypher/05-enrich-exposure.cypher` | Round trip: country exposure, pushed back on its own |

## 1. Pull the subgraph

```bash
relate pull --from demo.env --query cypher/01-pull.cypher --param seed=Nvidia --database ./nvidia.rl
```

Three statements run in one pull: Nvidia and its 18 direct competitors with all
their suppliers, customers, partners and competitors; every commercial
relationship between those companies; and the HQ city and country of the
supply base.

```
pulled 3928 new / 3090 reused nodes, 58384 new / 8878 reused rels (+ 0 constraints, 3 indexes; 17 schema skipped) to ./nvidia.rl
```

About 9 seconds. Change `seed=` to pull a different company's ecosystem.

```bash
relate info --database ./nvidia.rl
relate query -d ./nvidia.rl "MATCH (n) RETURN labels(n) AS label, count(*) AS n ORDER BY n DESC"
relate clone ./nvidia.rl ./nvidia-raw.rl      # keep an untouched copy of the pull
```

## 2. Analyse locally

```bash
relate query -d ./nvidia.rl --param seed=Nvidia < cypher/02-analyze.cypher
```

| Query | Question | Top answers |
|-------|----------|-------------|
| Q1 Chokepoints | Which suppliers do the most core companies share? | Micron (11 of 19), Corning (9), SK Hynix, TSMC (8) |
| Q2 Hidden dependencies | Who does Nvidia not buy from, but its suppliers do? | Applied Materials (via 7 suppliers), GlobalWafers, Lam Research |
| Q3 Frenemies | Which rivals are also suppliers, customers or partners? | Dell is all three; 12 of 18 rivals are at least one |
| Q4 Supply overlap | Which rival shares the most suppliers? | AMD (28 shared), Intel (27) |
| Q5 Geography | Where is the supply base headquartered? | United States (70), United Kingdom (14), Taiwan (10) |

## 3. Enrich the local graph

```bash
relate query -d ./nvidia.rl --param seed=Nvidia < cypher/03-enrich.cypher
```

This adds:

- uniqueness constraints on `Organization.uri`, `City.id`, `Country.uri` (push takes its merge keys from these)
- `ecosystemRole` (`seed` / `competitor`) on the 19 core companies
- `coreCustomerCount` and `isChokepoint` on their suppliers
- 115 `SHARES_SUPPLIERS_WITH {shared, jaccard}` relationships between core companies
- 43 `INDIRECTLY_DEPENDS_ON {viaCount, via}` relationships from Nvidia to its tier-2 dependencies

```bash
relate query -d ./nvidia.rl "MATCH ()-[r:SHARES_SUPPLIERS_WITH|INDIRECTLY_DEPENDS_ON]->() RETURN type(r) AS derived, count(*) AS rels"
```

## 4. Start Neo4j in Docker

```bash
docker compose up -d --wait
docker exec -i companies-local cypher-shell -u neo4j -p relate-demo-pw < cypher/00-target-schema.cypher
```

## 5. Push

```bash
export RELATE_EXPRESSION_MEMORY_LIMIT=1gb   # required in this shell, see "Things to know"

relate push --to local.env --database ./nvidia.rl --dry-run     # plan only, nothing sent
relate push --to local.env --database ./nvidia.rl               # 62,470 rows in about 6 s
relate push --to local.env --database ./nvidia.rl               # again: 0 created, all updated
```

Without the export, the whole-store push stops with
`This statement tried to build a single value of 256 MB`. The error suggests
`--expression-memory-limit`, but `push` rejects that flag; only the
environment variable works. To set it for a single command instead:

```bash
RELATE_EXPRESSION_MEMORY_LIMIT=1gb relate push --to local.env --database ./nvidia.rl --dry-run
```

Scoped pushes send only part of the store:

```bash
# only the derived relationships and their endpoint nodes
relate push --to local.env -d ./nvidia.rl --types SHARES_SUPPLIERS_WITH,INDIRECTLY_DEPENDS_ON

# only what a query returns
relate push --to local.env -d ./nvidia.rl \
  --query 'MATCH p = (:Organization {name: "Nvidia"})-[:INDIRECTLY_DEPENDS_ON]->(:Organization) RETURN p'
```

## 6. Look at it in Neo4j

Open <http://localhost:7474> (user `neo4j`, password `relate-demo-pw`):

```cypher
MATCH p = (:Organization {name: 'Nvidia'})-[:INDIRECTLY_DEPENDS_ON]->(d)
RETURN p ORDER BY d.coreCustomerCount DESC LIMIT 25
```

## 7. Round trip: push only the results back

Steps 1 to 5 migrate a piece of the shared graph to a new database. The other
way to finish is to leave the graph where it is and send back only what was
learned. The public demo server is not ours to write to, so this uses the
Docker Neo4j from step 5 as the shared instance.

```bash
# a smaller pull, filtered on a property that step 3 wrote
relate pull --from local.env --query cypher/04-pull-exposure.cypher --database ./exposure.rl

# add SOURCES_FROM relationships and a chokepointSuppliers score per country
relate query -d ./exposure.rl < cypher/05-enrich-exposure.cypher

# send back only the new relationship type and its end nodes
relate push --to local.env --database ./exposure.rl --types SOURCES_FROM --dry-run
relate push --to local.env --database ./exposure.rl --types SOURCES_FROM
```

```
pulled 2792 new / 2158 reused nodes, 7031 new / 1101 reused rels (+ 3 constraints, 0 indexes; 0 schema skipped) to ./exposure.rl
pushed 645 rows in 3 statements (427669 bytes) in 192 ms
```

The push creates 548 relationships and updates the 97 nodes at their ends. The
other 3,831 nodes in the target are not written. This pull brings the three
constraints down with it, so no merge keys need to be declared.

Then in Neo4j:

```cypher
MATCH (c:Organization)-[e:SOURCES_FROM]->(:Country {name: 'Taiwan'})
RETURN c.name AS company, e.suppliers AS suppliers, e.share AS share
ORDER BY e.share DESC LIMIT 5
```

**If the target changed while you were working.** Push sends whole nodes, so
`--nodes-update` decides what happens to a node edited on both sides. Tested
by adding a `riskOwner` property and changing `nbEmployees` on the target
between the pull and the push:

| Policy | Property only on the target | Property changed on both |
|--------|-----------------------------|--------------------------|
| `add` (default) | kept | overwritten with the local value |
| `replace` | removed | overwritten with the local value |
| `skip` | kept | kept; existing nodes are not written, new relationships still are |

## Things to know

- **Source constraints are not carried over.** The demo server reports its
  constraints as type `UNIQUENESS`, which this Relate version skips (the
  `pull skipped constraint` warnings). `03-enrich.cypher` recreates them
  locally; without them, push reports every label as unkeyed and skips it
  unless you pass `--merge-key Organization:uri` and so on.
- **Push does not create constraints on the target.** Without
  `00-target-schema.cypher` the same push takes about 2 minutes instead of 6
  seconds, because every `MERGE` is a label scan.
- **The whole-store push needs `RELATE_EXPRESSION_MEMORY_LIMIT=1gb`.**
  `Organization` nodes carry large properties, and the default 256 MiB cap
  stops the push. `push` has no flag for it, only the environment variable.
  The scoped pushes above fit in the default.
- **Use the `neo4j+s://` URI for the source.** Relate talks to the HTTP Query
  API, and resolves `neo4j+s://demo.neo4jlabs.com:7687` to
  `https://demo.neo4jlabs.com:7473`. A plain `neo4j://` URI resolves to
  unencrypted HTTP, which needs `--allow-plaintext`.

## How pull and push work

Both are one-shot copy commands over Neo4j's HTTP Query API, not a sync
protocol. Pull copies whatever graph elements a Cypher query returns into an
empty local store. Push turns the local store into batched `MERGE` statements
keyed on your uniqueness constraints.

Everything here was checked on Relate v1.3.0 with dry runs and small throwaway
stores, except `--updated-at`, which is described from the docs.

### Pull

**Connection.** `--from` is an env file with `NEO4J_URI`, `NEO4J_USERNAME`,
`NEO4J_PASSWORD` and optional `NEO4J_DATABASE`. Relate never speaks Bolt here:
it maps a Bolt URI to the server's HTTP endpoint (`neo4j+s://host:7687` becomes
`https://host:7473`).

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

- Nodes arrive whole: all labels and all properties, with types preserved (a
  `DATE` stays a `DATE` through the full round trip). You cannot project a
  subset of properties.
- De-duplication is by the remote's element ID, within that one pull. That is
  what "3090 reused nodes" in the output means.
- The remote ID is not kept afterwards. Local nodes get new IDs and no tracking
  property.
- The destination must be empty. A second pull into the same store fails with
  `pull writes into an empty database only`, so there is no incremental
  re-pull.
- Schema is replayed where it can be. From the demo server the three RANGE
  indexes came across; the uniqueness constraints (which that server lists as
  type `UNIQUENESS`) and the fulltext and vector indexes were skipped with
  warnings. From a Neo4j 2026.10 container, which lists them as
  `NODE_PROPERTY_UNIQUENESS`, the constraints came across too.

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
| `--dry-run`, `--json` | Print the plan, with the exact statements, without sending |

**Where the merge keys come from.** Push reads the local store's uniqueness
constraints. `Organization.uri IS UNIQUE` produces:

```cypher
UNWIND $rows AS row MERGE (n:`Organization` {`uri`: row.key.`uri`}) SET n += row.props
```

- A composite constraint gives a composite key
  (`MERGE (n:Flight {carrier: …, number: …})`).
- A label with no constraint is reported as `(unkeyed)` and skipped, never
  guessed. Relationships touching it are skipped too.
- `--merge-key` overrides the constraint. `--unkeyed-labels create` switches to
  a plain `CREATE`, which duplicates on re-push.
- If any node in scope lacks its key property, the whole push fails before
  sending anything.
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

With no relationship key, that means one relationship per type between a given
pair, so parallel relationships of the same type collapse into one. Use
`--rel-key` if you have them.

**Update policies.**

- `add` runs `SET += props`, which keeps properties that exist only on the
  remote.
- `replace` runs `SET = props`, which overwrites them.
- `skip` only creates what is missing.

Nothing is ever deleted remotely.

**Scope rules.**

- `--types` brings both end nodes along.
- `--labels` sends those nodes and the relationships between them.
  Relationships leaving the set are reported as `(dangling)` and skipped.
- `--query` runs on the local store and follows the same rule as pull: graph
  elements only, and a bare `RETURN r` is dangling.

**The report.** A real push reads the remote's existing keys first, so the
table shows created versus updated per label and type. A dry run does not
contact the remote, so it reports everything as "created".

**Round-tripping.** Keys are business properties, not element IDs, so a
pull-then-push round trip is only safe for labels that have a unique property.

## Reset

```bash
docker compose down -v
rm -f nvidia.rl nvidia-raw.rl exposure.rl
```
