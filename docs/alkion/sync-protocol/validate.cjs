#!/usr/bin/env node
// SPDX-License-Identifier: AGPL-3.0-only
//
// Checks every example of the Alkion sync protocol v1 against its schema.
//
//   node docs/alkion/sync-protocol/validate.cjs
//
// Needs the `ajv` package (version 8, JSON Schema 2020-12), resolvable by
// Node: installed globally, in a node_modules above this folder, or on
// NODE_PATH. Nothing is installed by this script.
//
// An example named <schema>.valid[.N].json must pass schemas/<schema>.schema.json;
// one named <schema>.invalid[.N].json must fail it. Every schema needs at
// least one of each.
'use strict';

const fs = require('fs');
const path = require('path');

let Ajv2020;
try {
  Ajv2020 = require('ajv/dist/2020');
} catch (error) {
  console.error('validate: the ajv package (v8) is not available to Node.');
  console.error('Install it where Node can find it, or set NODE_PATH, and run again.');
  process.exit(2);
}

const root = __dirname;
const schemaDir = path.join(root, 'schemas');
const exampleDir = path.join(root, 'examples');
const read = (file) => JSON.parse(fs.readFileSync(file, 'utf8'));

const ajv = new (Ajv2020.default || Ajv2020)({ allErrors: true, strict: true, strictTypes: false, strictRequired: false });
const names = fs
  .readdirSync(schemaDir)
  .filter((f) => f.endsWith('.schema.json'))
  .sort();
for (const file of names) ajv.addSchema(read(path.join(schemaDir, file)));

const seen = new Map();
let failures = 0;
const examples = fs.readdirSync(exampleDir).filter((f) => f.endsWith('.json')).sort();
for (const file of examples) {
  const match = /^(.+)\.(valid|invalid)(\.\d+)?\.json$/.exec(file);
  if (!match) {
    console.error(`FAIL ${file}: name is not <schema>.valid|invalid[.N].json`);
    failures++;
    continue;
  }
  const [, schema, expected] = match;
  const id = `${schema}.schema.json`;
  const validate = ajv.getSchema(id);
  if (!validate) {
    console.error(`FAIL ${file}: no schema ${id}`);
    failures++;
    continue;
  }
  const passed = validate(read(path.join(exampleDir, file)));
  const counts = seen.get(id) || { valid: 0, invalid: 0 };
  counts[expected]++;
  seen.set(id, counts);
  if (passed === (expected === 'valid')) {
    console.log(`ok   ${file}`);
  } else {
    failures++;
    console.error(`FAIL ${file}: expected ${expected}`);
    if (!passed) console.error(JSON.stringify(validate.errors, null, 2));
  }
}
for (const file of names) {
  if (file === 'common.schema.json') continue;
  const counts = seen.get(file) || { valid: 0, invalid: 0 };
  if (counts.valid < 1 || counts.invalid < 1) {
    failures++;
    console.error(`FAIL ${file}: needs at least one valid and one invalid example`);
  }
}
console.log(failures === 0 ? `PASS: ${examples.length} examples, ${names.length} schemas` : `FAIL: ${failures} problem(s)`);
process.exit(failures === 0 ? 0 : 1);
