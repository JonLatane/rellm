// `node join-table-rows.js protocol.md`: puts every table row of the generated docs on one line. protoc-gen-doc keeps the blank lines between
// the paragraphs of a comment, and in Markdown a blank line ends the table: the rest of that row, and every row after it, would show as text.
const fs = require("fs");
const file = process.argv[2];
const lines = fs.readFileSync(file, "utf8").split("\n");
const joined = [];
for (let i = 0; i < lines.length; i++) {
  let row = lines[i];
  if (row.startsWith("| ") && !row.trimEnd().endsWith("|")) {
    const paragraphs = [row];
    while (!paragraphs[paragraphs.length - 1].trimEnd().endsWith("|")) {
      i++;
      if (i >= lines.length || lines[i].startsWith("#")) throw new Error(`${file}: a table row that never ends: ${row.slice(0, 80)}`);
      if (lines[i].trim() !== "") paragraphs.push(lines[i]);
    }
    row = paragraphs.join("<br><br>");
  }
  joined.push(row);
}
fs.writeFileSync(file, joined.join("\n"));
