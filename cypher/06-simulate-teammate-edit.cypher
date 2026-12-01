// Run on the push target between the pull and the push in step 7, to see what
// each --nodes-update policy does to a node that changed on both sides.
// riskOwner is a property the local copy has never seen; nbEmployees is one it
// holds an older value for (36000).
MATCH (o:Organization {name: 'Nvidia'})
SET o.riskOwner = 'supply-chain-team',
    o.nbEmployees = 42000
RETURN o.name AS name, o.riskOwner AS riskOwner, o.nbEmployees AS nbEmployees;
