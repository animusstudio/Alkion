// Installed display geometry, independent of any recorded semantic mapping.
// Every triangle of the figure has one muscle group, for picking: its vertices
// point at one column of regions.png, whose value is the index in
// surfaceRegions. For color, every vertex holds its share of up to four groups.
export const surfaceProjectionRevision='alkion-surface-7';
export const surfaceRegions=Object.freeze([null,'chest','back','shoulders','quads','hamstrings','calves','biceps','triceps','glutes','core','forearms','adductors','abductors']);
