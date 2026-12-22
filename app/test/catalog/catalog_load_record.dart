// Recorded 2026-12-15 from the catalog loader before task T2 of plan
// 2026-12-14-startup-draft-saving, which hashed and decoded each file twice.
// catalog_load_equivalence_test.dart compares every load with this record.
// An import of another export changes two rows: 'reader real bundle' and
// 'loader real changed manifest.json' (the changed byte falls elsewhere).

/// Accepted fixture → fingerprint of the loaded catalog
/// (`catalogFingerprint`).
const recordedCatalogFingerprints = <String, String>{
  'reader real bundle':
      '205589844098984fd4db64210e21d431d21ecd309a2427618dc5f0551abf1e51',
  'reader synthetic data files only':
      'c47c08058950bea7365d58cb6781629a5ec2e76692fe0dc48b1c549e68542c8a',
  'reader synthetic with notices and schema copies':
      'e2f754af21b177885b2cba0c5afdff4dca47c656db8d4b549d155c86d594ebd3',
  'reader resealed source artifact muscle_bundle_sha256':
      'fb1839c00e456a83f49fb6a93928c55dcc4736d0e30d53da1a6de8bb0418913a',
  'reader resealed source artifact scope_registry_sha256':
      '0f5072463a1a0e31fd73bff3335207f6e52ac0babb5f0dda36e2aee5522f39ba',
  'reader resealed source artifact browse_classification_sha256':
      '4883aebe26f623f25dfedd0702893860c78714b94826ea46c88c30c2a7fa51b2',
  'reader vocabulary only a selector names':
      '27b859feeab8f08ae2e3a69878d5f9fc6c1707c506acdf09be4616ca9204047d',
  'reader facet value only a positive selector names':
      '672a437405d03d884d644387cbf8e7c1edfdf5dd0bb95d7aa5f16cb27f20a6f2',
  'reader vocabulary only a scoped_terms row names':
      'f1ef09851747f14376f2f599bc76262a452577ad3f1221f1cb553437984bb9c8',
  'reader vocabulary only a abbreviations row names':
      '44be4e0e218935eb97abe19c7980f26cf65a7c5929694263ccb0429f13984f3a',
  'reader sealed neutral scope edit':
      '5818561b3d5733dccc772d8fea166116a0463395ce4c707ea1781b6eba3ec395',
  'reader repinned source title':
      '3564ce9f5857a2fbea4320503eaba544ef9cdbe9c3784df9c50f6f447ea9dc14',
  'bytes public fixture with browse':
      '5fa72bab56d3acf803703f1d525d7b10f261146c8020eec47874e93daead6875',
  'bytes public fixture without browse':
      '1183ea86f2d22fc38d9e2416095678d5d63371092bfe6b46fa527e089f2de7cf',
  'bytes legacy synthetic catalog':
      '846218e14e7bed22c6009159426a984309cebe73e0bb806628e316ffa3985c46',
  'bytes legacy synthetic catalog with expected digest':
      '846218e14e7bed22c6009159426a984309cebe73e0bb806628e316ffa3985c46',
  'bytes support synthetic catalog':
      '846218e14e7bed22c6009159426a984309cebe73e0bb806628e316ffa3985c46',
  'bytes support synthetic catalog with browse':
      '2bd20ad47ae98cd70a01cc42920ccdbc30d28e989e240c0cfafdb99bb26330e1',
  'bytes muscle fixture':
      'f5db1003c0e09b94b53ea47e71433886210fc1182a75128bc8ddfe8c9175570a',
  'bytes muscle fixture legacy':
      'a208121a7e712825f8c0e7913f197c99a1ee18aa2b210da15aa22f5aa2247bde',
  'bytes muscle fixture unknown execution':
      '7ac003dd78abde507ff4311d4d0db9294b5b6de14ad63cc32141ca4dbae60715',
  'bytes muscle fixture next revision':
      '870e09e084eb88f97c32bf1e58e346899be21b9a90ec64e4e21845974b130e61',
  'bytes muscle fixture high confidence':
      'da77a4f76aad83e6e2c9b524ac6f1b8933d5526c1e59873239206463ecc75a7d',
  'bytes muscle fixture inferred':
      '1c483f4e077adeabf42bc193acc010d40a6bf48dd413214c3121ecf2f0c9a1b6',
  'bytes muscle fixture partial coverage':
      '6bdeaadc303cccc8a07c6b14c5659863e1d95bb3a43c72196db608c4280d8cca',
  'bytes muscle fixture second scope revision':
      'f756a63c61f6ba22b7628e77d1a8d6486404d75e463ec0f3f2f66b387f56562f',
  'bytes browse valid':
      '8a8777f16ec46158ff170b8f7ef797ba7ba417801bf5f69e8fda8d0ecb236f0c',
  'bytes browse expected digest bad':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #0':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #1':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #2':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #3':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #4':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #5':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #6':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #7':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #8':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #9':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #10':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #11':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #12':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #13':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #14':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #15':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #16':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #17':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #18':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #19':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse mutation #20':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
  'bytes browse malformed JSON':
      '0767d8dbc887c3dc6d5da490f9b61ac8287b26664cf91ec31b04c8ac97a2355a',
};

/// Refused fixture → the exact refusal message (`accepted` for none).
const recordedCatalogRefusals = <String, String>{
  'manifest missing': 'Missing bundle manifest',
  'manifest version #0': 'Unsupported manifest format/version',
  'manifest version #1': 'Unsupported manifest format/version',
  'manifest version #2': 'Unsupported manifest format/version',
  'manifest version #3': 'Unsupported manifest format/version',
  'manifest version #4': 'Unsupported manifest format/version',
  'manifest version #5': 'Unsupported manifest format/version',
  'manifest closed schema #0': 'Manifest violates its schema',
  'manifest closed schema #1': 'Manifest violates its schema',
  'manifest closed schema #2': 'Manifest violates its schema',
  'manifest closed schema #3': 'Manifest violates its schema',
  'manifest closed schema #4': 'Manifest violates its schema',
  'manifest closed schema #5': 'Manifest violates its schema',
  'manifest closed schema #6': 'Manifest violates its schema',
  'manifest non-canonical #0': 'Non-canonical file: manifest.json',
  'manifest non-canonical #1': 'Non-canonical file: manifest.json',
  'manifest non-canonical #2': 'Non-canonical file: manifest.json',
  'manifest non-canonical #3': 'Non-canonical file: manifest.json',
  'manifest expected pair differs #0': 'Approval pair mismatch',
  'manifest expected pair differs #1': 'Approval pair mismatch',
  'manifest resealed muscle_bundle_sha256 with the expected pair':
      'Approval pair mismatch',
  'manifest resealed scope_registry_sha256 with the expected pair':
      'Approval pair mismatch',
  'manifest resealed browse_classification_sha256 with the expected pair':
      'Approval pair mismatch',
  'file set unlisted #0': 'Bundle file not listed in manifest',
  'file set unlisted #1': 'Bundle file not listed in manifest',
  'file set unlisted #2': 'Bundle file not listed in manifest',
  'file set listed absent browse.json':
      'Listed bundle file missing: browse.json',
  'file set listed absent catalog.json':
      'Listed bundle file missing: catalog.json',
  'file set listed absent muscle-scopes.json':
      'Listed bundle file missing: muscle-scopes.json',
  'file set listed absent muscles.json':
      'Listed bundle file missing: muscles.json',
  'file set listed absent NOTICE.md': 'Listed bundle file missing: NOTICE.md',
  'file set missing data file browse.json': 'Missing data file: browse.json',
  'file set missing data file catalog.json': 'Missing data file: catalog.json',
  'file set missing data file muscle-scopes.json':
      'Missing data file: muscle-scopes.json',
  'file set missing data file muscles.json': 'Missing data file: muscles.json',
  'file set unsupported README.md': 'Unsupported bundle file: README.md',
  'file set unsupported extra.json': 'Unsupported bundle file: extra.json',
  'file set unsupported schemas/other.schema.json':
      'Unsupported bundle file: schemas/other.schema.json',
  'file set unsupported notes/NOTICE.md':
      'Unsupported bundle file: notes/NOTICE.md',
  'file set path trick unlisted "schemas/../catalog.json"':
      'Bundle file not listed in manifest',
  'file set path trick listed "schemas/../catalog.json"':
      'Manifest violates its schema',
  'file set path trick unlisted "Catalog.json"':
      'Bundle file not listed in manifest',
  'file set path trick listed "Catalog.json"':
      'Unsupported bundle file: Catalog.json',
  'file set path trick unlisted "catalog.json\\n"':
      'Bundle file not listed in manifest',
  'file set path trick listed "catalog.json\\n"':
      'Manifest violates its schema',
  'file set path trick unlisted "/catalog.json"':
      'Bundle file not listed in manifest',
  'file set path trick listed "/catalog.json"': 'Manifest violates its schema',
  'file set path trick unlisted "schemas\\\\catalog.schema.json"':
      'Bundle file not listed in manifest',
  'file set path trick listed "schemas\\\\catalog.schema.json"':
      'Manifest violates its schema',
  'file set duplicate listing': 'Duplicate listed file: catalog.json',
  'file set unsorted listing': 'Manifest files are not path-sorted',
  'file set self listing': 'Manifest lists itself',
  'digest flipped browse.json': 'File digest mismatch: browse.json',
  'digest flipped catalog.json': 'File digest mismatch: catalog.json',
  'digest flipped muscle-scopes.json':
      'File digest mismatch: muscle-scopes.json',
  'digest flipped muscles.json': 'File digest mismatch: muscles.json',
  'digest flipped LICENSE.txt': 'File digest mismatch: LICENSE.txt',
  'digest flipped NOTICE.md': 'File digest mismatch: NOTICE.md',
  'digest flipped PROVENANCE.md': 'File digest mismatch: PROVENANCE.md',
  'digest flipped schemas/browse.schema.json':
      'File digest mismatch: schemas/browse.schema.json',
  'digest flipped schemas/catalog.schema.json':
      'File digest mismatch: schemas/catalog.schema.json',
  'digest flipped schemas/manifest.schema.json':
      'File digest mismatch: schemas/manifest.schema.json',
  'digest flipped schemas/muscle-scopes.schema.json':
      'File digest mismatch: schemas/muscle-scopes.schema.json',
  'digest flipped schemas/muscles.schema.json':
      'File digest mismatch: schemas/muscles.schema.json',
  'digest export #0': 'Export digest mismatch',
  'digest export #1': 'Export digest mismatch',
  'digest export #2': 'Export digest mismatch',
  'digest export #3': 'Export digest mismatch',
  'canonical browse.json #0': 'Non-canonical file: browse.json',
  'canonical browse.json #1': 'Non-canonical file: browse.json',
  'canonical browse.json #2': 'Non-canonical file: browse.json',
  'canonical browse.json #3': 'Non-canonical file: browse.json',
  'canonical browse.json #4': 'Non-canonical file: browse.json',
  'canonical browse.json #5': 'Non-canonical file: browse.json',
  'canonical catalog.json #0': 'Non-canonical file: catalog.json',
  'canonical catalog.json #1': 'Non-canonical file: catalog.json',
  'canonical catalog.json #2': 'Non-canonical file: catalog.json',
  'canonical catalog.json #3': 'Non-canonical file: catalog.json',
  'canonical catalog.json #4': 'Non-canonical file: catalog.json',
  'canonical catalog.json #5': 'Non-canonical file: catalog.json',
  'canonical muscle-scopes.json #0': 'Non-canonical file: muscle-scopes.json',
  'canonical muscle-scopes.json #1': 'Non-canonical file: muscle-scopes.json',
  'canonical muscle-scopes.json #2': 'Non-canonical file: muscle-scopes.json',
  'canonical muscle-scopes.json #3': 'Non-canonical file: muscle-scopes.json',
  'canonical muscle-scopes.json #4': 'Non-canonical file: muscle-scopes.json',
  'canonical muscle-scopes.json #5': 'Non-canonical file: muscle-scopes.json',
  'canonical muscles.json #0': 'Non-canonical file: muscles.json',
  'canonical muscles.json #1': 'Non-canonical file: muscles.json',
  'canonical muscles.json #2': 'Non-canonical file: muscles.json',
  'canonical muscles.json #3': 'Non-canonical file: muscles.json',
  'canonical muscles.json #4': 'Non-canonical file: muscles.json',
  'canonical muscles.json #5': 'Non-canonical file: muscles.json',
  'canonical catalog not strict UTF-8 JSON #0':
      'Non-canonical file: catalog.json',
  'canonical catalog not strict UTF-8 JSON #1': 'Invalid JSON: catalog.json',
  'canonical catalog not strict UTF-8 JSON #2':
      'Expected JSON object: catalog.json',
  'schema copy drift schemas/browse.schema.json':
      'Schema copy differs: schemas/browse.schema.json',
  'schema copy drift schemas/catalog.schema.json':
      'Schema copy differs: schemas/catalog.schema.json',
  'schema copy drift schemas/manifest.schema.json':
      'Schema copy differs: schemas/manifest.schema.json',
  'schema copy drift schemas/muscle-scopes.schema.json':
      'Schema copy differs: schemas/muscle-scopes.schema.json',
  'schema copy drift schemas/muscles.schema.json':
      'Schema copy differs: schemas/muscles.schema.json',
  'schema copy invalid JSON #0': 'Invalid JSON: schemas/catalog.schema.json',
  'schema copy invalid JSON #1': 'Invalid JSON: schemas/catalog.schema.json',
  'lineage manifest catalog_revision': 'Manifest catalog revision mismatch',
  'lineage manifest search_revision': 'Manifest search revision mismatch',
  'lineage manifest browse_classification_revision':
      'Manifest browse revision mismatch',
  'lineage manifest execution digest': 'Manifest execution digest mismatch',
  'lineage muscle execution digest': 'Manifest execution digest mismatch',
  'lineage muscle catalog revision': 'Manifest execution digest mismatch',
  'lineage manifest muscle reference #0':
      'Manifest muscle bundle reference mismatch',
  'lineage manifest muscle reference #1':
      'Manifest muscle bundle reference mismatch',
  'lineage catalog muscle reference not repinned':
      'Manifest muscle bundle reference mismatch',
  'lineage catalog muscle reference #0':
      'Manifest muscle bundle reference mismatch',
  'lineage catalog muscle reference #1':
      'Manifest muscle bundle reference mismatch',
  'lineage manifest scope reference #0':
      'Manifest scope registry reference mismatch',
  'lineage manifest scope reference #1':
      'Manifest scope registry reference mismatch',
  'lineage muscle scope registry digest':
      'Manifest scope registry reference mismatch',
  'lineage muscle scope registry revision':
      'Manifest scope registry reference mismatch',
  'lineage browse projection not repinned': 'Browse catalog binding mismatch',
  'lineage browse catalog revision': 'Browse catalog binding mismatch',
  'lineage manifest source catalog': 'Browse source binding mismatch',
  'lineage count abbreviations': 'Manifest count mismatch: abbreviations',
  'lineage count aliases': 'Manifest count mismatch: aliases',
  'lineage count anatomy_nodes': 'Manifest count mismatch: anatomy_nodes',
  'lineage count browse_groups': 'Manifest count mismatch: browse_groups',
  'lineage count claims': 'Manifest count mismatch: claims',
  'lineage count collections': 'Manifest count mismatch: collections',
  'lineage count families': 'Manifest count mismatch: families',
  'lineage count measurement_profiles':
      'Manifest count mismatch: measurement_profiles',
  'lineage count muscle_anatomy_nodes':
      'Manifest count mismatch: muscle_anatomy_nodes',
  'lineage count profiles': 'Manifest count mismatch: profiles',
  'lineage count relationships': 'Manifest count mismatch: relationships',
  'lineage count scoped_terms': 'Manifest count mismatch: scoped_terms',
  'lineage count scopes': 'Manifest count mismatch: scopes',
  'lineage count semantic_mappings':
      'Manifest count mismatch: semantic_mappings',
  'lineage count sources': 'Manifest count mismatch: sources',
  'lineage count variants': 'Manifest count mismatch: variants',
  'lineage editorial status families':
      'Manifest editorial status mismatch: families',
  'lineage editorial status variants':
      'Manifest editorial status mismatch: variants',
  'lineage editorial status collections':
      'Manifest editorial status mismatch: collections',
  'lineage editorial status aliases':
      'Manifest editorial status mismatch: aliases',
  'lineage editorial status scoped_terms':
      'Manifest editorial status mismatch: scoped_terms',
  'lineage editorial status abbreviations':
      'Manifest editorial status mismatch: abbreviations',
  'lineage editorial status anatomy_nodes':
      'Manifest editorial status mismatch: anatomy_nodes',
  'lineage editorial status muscle_anatomy_nodes':
      'Manifest editorial status mismatch: muscle_anatomy_nodes',
  'lineage editorial status semantic_mappings':
      'Manifest editorial status mismatch: semantic_mappings',
  'lineage editorial status profiles':
      'Manifest editorial status mismatch: profiles',
  'lineage browse schema': 'Browse violates its schema',
  'lineage browse does not load': 'Bundle browse did not load',
  'lineage catalog not public': 'Bundle catalog is not public',
  'reachable orphan claim': 'Claims not referenced by any relationship',
  'reachable orphan source': 'Sources not referenced by any claim',
  'reachable orphan scope #0': 'Scopes not referenced by any profile',
  'reachable orphan scope #1': 'Scopes not referenced by any profile',
  'vocabulary unused #0': 'Unused equipment kind: kettlebell',
  'vocabulary unused #1': 'Unused facet value: grip=pronated',
  'vocabulary unused #2': 'Unused facet value: stance=sumo',
  'malformed browse.json invalid UTF-8': 'Invalid JSON: browse.json',
  'malformed browse.json encoded surrogate': 'Invalid JSON: browse.json',
  'malformed browse.json truncated': 'Invalid JSON: browse.json',
  'malformed browse.json unclosed': 'Invalid JSON: browse.json',
  'malformed browse.json array': 'Expected JSON object: browse.json',
  'malformed catalog.json invalid UTF-8': 'Invalid JSON: catalog.json',
  'malformed catalog.json encoded surrogate': 'Invalid JSON: catalog.json',
  'malformed catalog.json truncated': 'Invalid JSON: catalog.json',
  'malformed catalog.json unclosed': 'Invalid JSON: catalog.json',
  'malformed catalog.json array': 'Expected JSON object: catalog.json',
  'malformed muscle-scopes.json invalid UTF-8':
      'Invalid JSON: muscle-scopes.json',
  'malformed muscle-scopes.json encoded surrogate':
      'Invalid JSON: muscle-scopes.json',
  'malformed muscle-scopes.json truncated': 'Invalid JSON: muscle-scopes.json',
  'malformed muscle-scopes.json unclosed': 'Invalid JSON: muscle-scopes.json',
  'malformed muscle-scopes.json array':
      'Expected JSON object: muscle-scopes.json',
  'malformed muscles.json invalid UTF-8': 'Invalid JSON: muscles.json',
  'malformed muscles.json encoded surrogate': 'Invalid JSON: muscles.json',
  'malformed muscles.json truncated': 'Invalid JSON: muscles.json',
  'malformed muscles.json unclosed': 'Invalid JSON: muscles.json',
  'malformed muscles.json array': 'Expected JSON object: muscles.json',
  'malformed non-object row #0': 'Expected object: variant',
  'malformed non-object row #1': 'Invalid public schema: #',
  'malformed non-object row #2': 'Invalid public schema: #',
  'malformed non-object row #3': 'Invalid public schema: #',
  'malformed non-object row #4': 'Invalid public schema: #',
  'malformed non-object row #5': 'Browse violates its schema',
  'malformed non-object row #6': 'Browse violates its schema',
  'malformed manifest invalid UTF-8': 'Invalid JSON: manifest.json',
  'malformed manifest encoded surrogate': 'Invalid JSON: manifest.json',
  'malformed manifest truncated': 'Invalid JSON: manifest.json',
  'malformed manifest unclosed': 'Invalid JSON: manifest.json',
  'malformed manifest array': 'Expected JSON object: manifest.json',
  'malformed manifest row #0': 'Manifest violates its schema',
  'malformed manifest row #1': 'Manifest violates its schema',
  'malformed manifest row #2': 'Manifest violates its schema',
  'malformed manifest row #3': 'Manifest violates its schema',
  'malformed manifest row #4': 'Manifest violates its schema',
  'malformed manifest row #5': 'Manifest violates its schema',
  'version manifest spelling 1.0': 'Unsupported manifest format/version',
  'version manifest spelling 2': 'Unsupported manifest format/version',
  'version manifest spelling 0': 'Unsupported manifest format/version',
  'version manifest spelling -1': 'Unsupported manifest format/version',
  'version manifest spelling null': 'Unsupported manifest format/version',
  'version manifest spelling [1]': 'Unsupported manifest format/version',
  'version manifest format #0': 'Unsupported manifest format/version',
  'version manifest format #1': 'Unsupported manifest format/version',
  'version manifest format #2': 'Unsupported manifest format/version',
  'version manifest format #3': 'Unsupported manifest format/version',
  'version manifest format #4': 'Unsupported manifest format/version',
  'version catalog #0': 'Bundle catalog is not public',
  'version catalog #1': 'Bundle catalog is not public',
  'version catalog #2': 'Bundle catalog is not public',
  'version catalog #3': 'Bundle catalog is not public',
  'version catalog #4': 'Bundle catalog is not public',
  'version catalog #5': 'Bundle catalog is not public',
  'version catalog #6': 'Bundle catalog is not public',
  'version muscles #0': 'Invalid public schema: #',
  'version muscles #1': 'Invalid public schema: #',
  'version muscles #2': 'Invalid public schema: #',
  'version muscles #3': 'Invalid public schema: #',
  'version scopes #0': 'Invalid public schema: #',
  'version scopes #1': 'Invalid public schema: #',
  'version scopes #2': 'Invalid public schema: #',
  'version browse #0': 'Browse violates its schema',
  'version browse #1': 'Browse violates its schema',
  'version browse #2': 'Browse violates its schema',
  'version browse #3': 'Browse violates its schema',
  'digest one canonical byte browse.json': 'File digest mismatch: browse.json',
  'digest raw first byte browse.json': 'File digest mismatch: browse.json',
  'digest raw last byte browse.json': 'File digest mismatch: browse.json',
  'digest re-listed without export digest browse.json':
      'Export digest mismatch',
  'digest resealed with the old approval pair browse.json':
      'Approval pair mismatch',
  'digest one canonical byte catalog.json':
      'File digest mismatch: catalog.json',
  'digest raw first byte catalog.json': 'File digest mismatch: catalog.json',
  'digest raw last byte catalog.json': 'File digest mismatch: catalog.json',
  'digest re-listed without export digest catalog.json':
      'Export digest mismatch',
  'digest resealed with the old approval pair catalog.json':
      'Approval pair mismatch',
  'digest one canonical byte muscle-scopes.json':
      'File digest mismatch: muscle-scopes.json',
  'digest raw first byte muscle-scopes.json':
      'File digest mismatch: muscle-scopes.json',
  'digest raw last byte muscle-scopes.json':
      'File digest mismatch: muscle-scopes.json',
  'digest re-listed without export digest muscle-scopes.json':
      'Export digest mismatch',
  'digest resealed with the old approval pair muscle-scopes.json':
      'Approval pair mismatch',
  'digest one canonical byte muscles.json':
      'File digest mismatch: muscles.json',
  'digest raw first byte muscles.json': 'File digest mismatch: muscles.json',
  'digest raw last byte muscles.json': 'File digest mismatch: muscles.json',
  'digest re-listed without export digest muscles.json':
      'Export digest mismatch',
  'digest resealed with the old approval pair muscles.json':
      'Approval pair mismatch',
  'digest one canonical byte LICENSE.txt': 'File digest mismatch: LICENSE.txt',
  'digest raw first byte LICENSE.txt': 'File digest mismatch: LICENSE.txt',
  'digest raw last byte LICENSE.txt': 'File digest mismatch: LICENSE.txt',
  'digest re-listed without export digest LICENSE.txt':
      'Export digest mismatch',
  'digest resealed with the old approval pair LICENSE.txt':
      'Approval pair mismatch',
  'digest one canonical byte NOTICE.md': 'File digest mismatch: NOTICE.md',
  'digest raw first byte NOTICE.md': 'File digest mismatch: NOTICE.md',
  'digest raw last byte NOTICE.md': 'File digest mismatch: NOTICE.md',
  'digest re-listed without export digest NOTICE.md': 'Export digest mismatch',
  'digest resealed with the old approval pair NOTICE.md':
      'Approval pair mismatch',
  'digest one canonical byte PROVENANCE.md':
      'File digest mismatch: PROVENANCE.md',
  'digest raw first byte PROVENANCE.md': 'File digest mismatch: PROVENANCE.md',
  'digest raw last byte PROVENANCE.md': 'File digest mismatch: PROVENANCE.md',
  'digest re-listed without export digest PROVENANCE.md':
      'Export digest mismatch',
  'digest resealed with the old approval pair PROVENANCE.md':
      'Approval pair mismatch',
  'digest one canonical byte schemas/browse.schema.json':
      'File digest mismatch: schemas/browse.schema.json',
  'digest raw first byte schemas/browse.schema.json':
      'File digest mismatch: schemas/browse.schema.json',
  'digest raw last byte schemas/browse.schema.json':
      'File digest mismatch: schemas/browse.schema.json',
  'digest re-listed without export digest schemas/browse.schema.json':
      'Export digest mismatch',
  'digest resealed with the old approval pair schemas/browse.schema.json':
      'Approval pair mismatch',
  'digest one canonical byte schemas/catalog.schema.json':
      'File digest mismatch: schemas/catalog.schema.json',
  'digest raw first byte schemas/catalog.schema.json':
      'File digest mismatch: schemas/catalog.schema.json',
  'digest raw last byte schemas/catalog.schema.json':
      'File digest mismatch: schemas/catalog.schema.json',
  'digest re-listed without export digest schemas/catalog.schema.json':
      'Export digest mismatch',
  'digest resealed with the old approval pair schemas/catalog.schema.json':
      'Approval pair mismatch',
  'digest one canonical byte schemas/manifest.schema.json':
      'File digest mismatch: schemas/manifest.schema.json',
  'digest raw first byte schemas/manifest.schema.json':
      'File digest mismatch: schemas/manifest.schema.json',
  'digest raw last byte schemas/manifest.schema.json':
      'File digest mismatch: schemas/manifest.schema.json',
  'digest re-listed without export digest schemas/manifest.schema.json':
      'Export digest mismatch',
  'digest resealed with the old approval pair schemas/manifest.schema.json':
      'Approval pair mismatch',
  'digest one canonical byte schemas/muscle-scopes.schema.json':
      'File digest mismatch: schemas/muscle-scopes.schema.json',
  'digest raw first byte schemas/muscle-scopes.schema.json':
      'File digest mismatch: schemas/muscle-scopes.schema.json',
  'digest raw last byte schemas/muscle-scopes.schema.json':
      'File digest mismatch: schemas/muscle-scopes.schema.json',
  'digest re-listed without export digest schemas/muscle-scopes.schema.json':
      'Export digest mismatch',
  'digest resealed with the old approval pair schemas/muscle-scopes.schema.json':
      'Approval pair mismatch',
  'digest one canonical byte schemas/muscles.schema.json':
      'File digest mismatch: schemas/muscles.schema.json',
  'digest raw first byte schemas/muscles.schema.json':
      'File digest mismatch: schemas/muscles.schema.json',
  'digest raw last byte schemas/muscles.schema.json':
      'File digest mismatch: schemas/muscles.schema.json',
  'digest re-listed without export digest schemas/muscles.schema.json':
      'Export digest mismatch',
  'digest resealed with the old approval pair schemas/muscles.schema.json':
      'Approval pair mismatch',
  'forbidden catalog.json legacy_muscle_profiles #0':
      'Invalid public schema: #',
  'forbidden catalog.json source_refs #1': 'Invalid public schema: #',
  'forbidden catalog.json source_refs #2': 'Invalid public schema: #',
  'forbidden catalog.json evidence #3': 'Invalid public schema: #',
  'forbidden catalog.json review_status #4': 'Invalid public schema: #',
  'forbidden muscles.json actors #5': 'Invalid public schema: #',
  'forbidden muscles.json search_log #6': 'Invalid public schema: #',
  'forbidden muscles.json legacy_evidence #7': 'Invalid public schema: #',
  'forbidden muscles.json legacy_source_refs #8': 'Invalid public schema: #',
  'forbidden muscles.json profile_history #9': 'Invalid public schema: #',
  'forbidden muscles.json locator #10': 'Invalid public schema: #',
  'forbidden muscles.json establishes #11': 'Invalid public schema: #',
  'forbidden muscles.json setup_comparison #12': 'Invalid public schema: #',
  'forbidden muscles.json url #13': 'Invalid public schema: #',
  'forbidden muscles.json rationale #14': 'Invalid public schema: #',
  'forbidden muscles.json reasoning_chain #15': 'Invalid public schema: #',
  'forbidden muscles.json confidence_criteria #16': 'Invalid public schema: #',
  'forbidden muscles.json phase #17': 'Invalid public schema: #',
  'forbidden muscles.json coverage_note #18': 'Invalid public schema: #',
  'forbidden muscles.json human_review #19': 'Invalid public schema: #',
  'forbidden muscles.json change_rationale #20': 'Invalid public schema: #',
  'forbidden muscles.json researcher_id #21': 'Invalid public schema: #',
  'forbidden muscles.json reconciler_id #22': 'Invalid public schema: #',
  'forbidden muscles.json reconciliation #23': 'Invalid public schema: #',
  'forbidden muscles.json search_log #24': 'Invalid public schema: #',
  'forbidden muscles.json setup #25': 'Invalid public schema: #',
  'forbidden muscles.json dispositions #26': 'Invalid public schema: #',
  'forbidden muscles.json unresolved #27': 'Invalid public schema: #',
  'forbidden muscles.json contradictions #28': 'Invalid public schema: #',
  'forbidden muscles.json omitted_claims #29': 'Invalid public schema: #',
  'forbidden muscles.json closure_rationale #30': 'Invalid public schema: #',
  'forbidden muscles.json evidence_ids #31': 'Invalid public schema: #',
  'forbidden muscles.json evidence_ids #32': 'Invalid public schema: #',
  'forbidden muscle-scopes.json declared_by #33': 'Invalid public schema: #',
  'matrix lineage muscle binding catalog revision':
      'Manifest execution digest mismatch',
  'matrix lineage execution digest of fewer variants':
      'Manifest execution digest mismatch',
  'matrix lineage measurement meaning changed':
      'Manifest execution digest mismatch',
  'matrix lineage profile binding #0': 'Invalid assessment binding',
  'matrix lineage profile binding #1': 'Invalid assessment binding',
  'matrix lineage profile binding #2': 'Invalid assessment binding',
  'matrix lineage claim binding #0': 'Evidence execution mismatch',
  'matrix lineage claim binding #1': 'Evidence execution mismatch',
  'matrix lineage stale registry digest #0':
      'Manifest scope registry reference mismatch',
  'matrix lineage stale registry digest #1':
      'Manifest scope registry reference mismatch',
  'matrix lineage profile scope digest': 'Untrusted profile scope',
  'matrix lineage scope binding dropped': 'Untrusted profile scope',
  'matrix lineage scope binding execution': 'Invalid trusted scope',
  'matrix lineage stale muscle reference':
      'Manifest muscle bundle reference mismatch',
  'matrix lineage stale browse projection': 'Browse catalog binding mismatch',
  'matrix lineage browse variant revision': 'Bundle browse did not load',
  'loader synthetic other pair #0': 'Approval pair mismatch',
  'loader synthetic other pair #1': 'Approval pair mismatch',
  'loader synthetic other pair #2': 'Approval pair mismatch',
  'loader synthetic changed browse.json': 'File digest mismatch: browse.json',
  'loader synthetic missing browse.json':
      'Listed bundle file missing: browse.json',
  'loader synthetic changed catalog.json': 'File digest mismatch: catalog.json',
  'loader synthetic missing catalog.json':
      'Listed bundle file missing: catalog.json',
  'loader synthetic changed muscle-scopes.json':
      'File digest mismatch: muscle-scopes.json',
  'loader synthetic missing muscle-scopes.json':
      'Listed bundle file missing: muscle-scopes.json',
  'loader synthetic changed muscles.json': 'File digest mismatch: muscles.json',
  'loader synthetic missing muscles.json':
      'Listed bundle file missing: muscles.json',
  'loader synthetic changed LICENSE.txt': 'File digest mismatch: LICENSE.txt',
  'loader synthetic missing LICENSE.txt':
      'Listed bundle file missing: LICENSE.txt',
  'loader synthetic changed NOTICE.md': 'File digest mismatch: NOTICE.md',
  'loader synthetic missing NOTICE.md': 'Listed bundle file missing: NOTICE.md',
  'loader synthetic changed PROVENANCE.md':
      'File digest mismatch: PROVENANCE.md',
  'loader synthetic missing PROVENANCE.md':
      'Listed bundle file missing: PROVENANCE.md',
  'loader synthetic changed schemas/browse.schema.json':
      'File digest mismatch: schemas/browse.schema.json',
  'loader synthetic missing schemas/browse.schema.json':
      'Listed bundle file missing: schemas/browse.schema.json',
  'loader synthetic changed schemas/catalog.schema.json':
      'File digest mismatch: schemas/catalog.schema.json',
  'loader synthetic missing schemas/catalog.schema.json':
      'Listed bundle file missing: schemas/catalog.schema.json',
  'loader synthetic changed schemas/manifest.schema.json':
      'File digest mismatch: schemas/manifest.schema.json',
  'loader synthetic missing schemas/manifest.schema.json':
      'Listed bundle file missing: schemas/manifest.schema.json',
  'loader synthetic changed schemas/muscle-scopes.schema.json':
      'File digest mismatch: schemas/muscle-scopes.schema.json',
  'loader synthetic missing schemas/muscle-scopes.schema.json':
      'Listed bundle file missing: schemas/muscle-scopes.schema.json',
  'loader synthetic changed schemas/muscles.schema.json':
      'File digest mismatch: schemas/muscles.schema.json',
  'loader synthetic missing schemas/muscles.schema.json':
      'Listed bundle file missing: schemas/muscles.schema.json',
  'loader synthetic changed manifest.json':
      'File digest mismatch: muscle-scopes.json',
  'loader synthetic missing manifest.json': 'Missing bundle manifest',
  'loader synthetic extra file': 'Bundle file not listed in manifest',
  'loader synthetic extra schema': 'Bundle file not listed in manifest',
  'loader real changed manifest.json':
      'Unsupported bundle file: muscle-scopes.jsoo',
  'loader real changed LICENSE.txt': 'File digest mismatch: LICENSE.txt',
  'loader real changed muscles.json': 'File digest mismatch: muscles.json',
  'loader real changed NOTICE.md': 'File digest mismatch: NOTICE.md',
  'loader real changed catalog.json': 'File digest mismatch: catalog.json',
  'loader real changed browse.json': 'File digest mismatch: browse.json',
  'loader real changed schemas/manifest.schema.json':
      'File digest mismatch: schemas/manifest.schema.json',
  'loader real changed schemas/browse.schema.json':
      'File digest mismatch: schemas/browse.schema.json',
  'loader real changed schemas/catalog.schema.json':
      'File digest mismatch: schemas/catalog.schema.json',
  'loader real changed schemas/muscle-scopes.schema.json':
      'File digest mismatch: schemas/muscle-scopes.schema.json',
  'loader real changed schemas/muscles.schema.json':
      'File digest mismatch: schemas/muscles.schema.json',
  'loader real changed PROVENANCE.md': 'File digest mismatch: PROVENANCE.md',
  'loader real changed muscle-scopes.json':
      'File digest mismatch: muscle-scopes.json',
  'muscle public catalog without muscle files': 'Public muscle files required',
  'muscle bytes with trailing whitespace': 'Muscle bundle reference mismatch',
  'muscle legacy with an unknown execution':
      'Invalid variant references: 10000000-0000-4000-8000-000000000011',
  'muscle inference #0': 'Missing inference evidence',
  'muscle inference #1': 'Missing inference evidence',
  'muscle inference #2': 'Missing inference evidence',
  'muscle inference #3': 'Invalid relationship claim kind or role',
  'muscle high confidence #0': 'Unsupported high confidence',
  'muscle high confidence #1': 'Unsupported high confidence',
  'muscle high confidence #2': 'Invalid supporting claim',
  'muscle support #0': 'Invalid supporting claim',
  'muscle support #1': 'Invalid supporting claim',
  'muscle support #2': 'Invalid supporting claim',
  'muscle support #3': 'Invalid supporting claim',
  'muscle support #4': 'Missing direct relationship claim',
  'muscle support #5': 'Missing direct relationship claim',
  'muscle support #6': 'Missing direct relationship claim',
  'muscle coverage #0': 'Invalid assessment binding',
  'muscle coverage #1': 'Invalid public schema: #',
  'muscle coverage #2': 'Invalid public schema: #',
  'muscle fail closed #0': 'Unsupported catalog format/schema',
  'muscle fail closed #1': 'Unsupported catalog format/schema',
  'muscle fail closed #2': 'Expected list: muscle_profiles',
  'muscle fail closed #3': 'Invalid public schema: #',
  'muscle fail closed #4': 'Invalid public schema: #',
  'muscle fail closed #5': 'Invalid public schema: #',
  'muscle fail closed #6': 'Muscle side scope exceeds execution',
  'muscle fail closed #7': 'Invalid public schema: #',
  'muscle fail closed #8': 'Invalid evidence reference',
  'muscle fail closed #9': 'Unsupported claim granularity',
  'muscle fail closed #10': 'Invalid semantic mapping',
  'muscle fail closed #11': 'Invalid anatomy parent',
  'muscle fail closed #12': 'Invalid relationship',
  'muscle fail closed #13': 'Invalid relationship',
  'muscle fail closed #14': 'Evidence execution mismatch',
  'muscle fail closed #15': 'Invalid trusted scope',
  'muscle fail closed #16': 'Invalid trusted scope',
  'muscle fail closed #17': 'Invalid public schema: #',
  'muscle fail closed #18': 'Invalid assessment binding',
  'muscle stale #0': 'Trusted scope registry mismatch',
  'muscle stale #1': 'Trusted scope registry mismatch',
  'muscle stale #2': 'Invalid assessment binding',
  'muscle stale #3': 'Muscle execution catalog mismatch',
  'muscle stale #4': 'Muscle execution catalog mismatch',
  'muscle stale #5': 'Invalid assessment binding',
  'muscle forbidden #0': 'Invalid public schema: #',
  'muscle forbidden #1': 'Invalid public schema: #',
  'muscle forbidden #2': 'Invalid public schema: #',
  'muscle forbidden #3': 'Invalid public schema: #',
  'muscle forbidden #4': 'Invalid public schema: #',
  'muscle forbidden #5': 'Invalid public schema: #',
  'muscle forbidden #6': 'Invalid public schema: #',
  'muscle forbidden #7': 'Invalid public schema: #',
  'muscle forbidden #8': 'Invalid public schema: #',
  'muscle forbidden #9': 'Invalid public schema: #',
  'muscle forbidden #10': 'Invalid public schema: #',
  'muscle forbidden #11': 'Invalid public schema: #',
  'muscle forbidden #12': 'Invalid public schema: #',
  'muscle forbidden #13': 'Invalid public schema: #',
  'muscle forbidden #14': 'Invalid public schema: #',
  'muscle forbidden #15': 'Invalid public schema: #',
  'muscle forbidden #16': 'Invalid public schema: #',
  'muscle forbidden #17': 'Invalid public schema: #',
  'muscle forbidden #18': 'Invalid public schema: #',
  'muscle forbidden #19': 'Invalid public schema: #',
  'muscle forbidden #20': 'Invalid public schema: #',
  'muscle forbidden #21': 'Invalid public schema: #',
  'muscle forbidden #22': 'Invalid public schema: #',
  'muscle forbidden #23': 'Invalid public schema: #',
  'muscle forbidden #24': 'Invalid public schema: #',
  'muscle forbidden #25': 'Invalid public schema: #',
  'muscle forbidden #26': 'Invalid public schema: #',
  'legacy truncated JSON': 'Malformed catalog: FormatException',
  'legacy expected digest differs': 'Catalog digest mismatch',
  'legacy mutation #0': 'Unsupported catalog format/schema',
  'legacy mutation #1': 'Invalid stable ID: temporary-name',
  'legacy mutation #2':
      'Invalid variant references: 10000000-0000-4000-8000-000000000010',
  'legacy mutation #3':
      'Invalid variant references: 10000000-0000-4000-8000-000000000010',
  'legacy mutation #4':
      'Invalid variant references: 10000000-0000-4000-8000-000000000010',
  'legacy mutation #5':
      'Invalid variant references: 10000000-0000-4000-8000-000000000026',
  'legacy mutation #6':
      'Invalid variant references: 10000000-0000-4000-8000-000000000010',
  'legacy mutation #7': 'Invalid muscle relationship reference',
  'legacy mutation #8': 'Invalid muscle relationship reference',
  'legacy mutation #9': 'Unknown muscle profile contains claims',
  'legacy mutation #10': 'Unsupported measurement profile: load_reps',
  'legacy mutation #11': 'Invalid term target/qualifier',
  'legacy mutation #12': 'Invalid stable ID: bogus',
  'browse expected digest bad': 'Browse digest mismatch',
  'browse mutation #0': 'Unsupported or stale browse binding',
  'browse mutation #1': 'Unsupported or stale browse binding',
  'browse mutation #2': 'Unsupported or stale browse binding',
  'browse mutation #3': 'Unsupported or stale browse binding',
  'browse mutation #4': 'Unsupported or stale browse binding',
  'browse mutation #5': 'Invalid browse variant binding',
  'browse mutation #6': 'Invalid browse variant binding',
  'browse mutation #7': 'Incomplete browse coverage',
  'browse mutation #8': 'Invalid browse variant binding',
  'browse mutation #9': 'Duplicate or unsupported browse group',
  'browse mutation #10': 'Duplicate or unsupported browse group',
  'browse mutation #11': 'Invalid browse roles',
  'browse mutation #12': 'Duplicate browse values',
  'browse mutation #13': 'Invalid browse roles',
  'browse mutation #14': 'Invalid browse roles',
  'browse mutation #15': 'Invalid browse roles',
  'browse mutation #16': 'Invalid browse roles',
  'browse mutation #17': 'Invalid browse roles',
  'browse mutation #18': 'Unsupported browse fields',
  'browse mutation #19': 'Duplicate browse values',
  'browse mutation #20': 'Unsupported browse fields',
  'browse malformed JSON': 'error FormatException',
  'browse core digest still enforced': 'Catalog digest mismatch',
};
