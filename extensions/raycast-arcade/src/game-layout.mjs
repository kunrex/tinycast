// Detail code fences scroll instead of scaling. Keep the ASCII artwork intact,
// but give it an image frame that fits the 427 x 361 pt list-detail viewport.
export function fitAsciiBoard(markdown, appearance, maxWidth = 425) {
  return markdown.replace(/```\n?([\s\S]*?)```/g, (_, board) => {
    const rows = board.replace(/\n$/, "").split("\n");
    const width = Math.max(1, ...rows.map((row) => row.length)) * 8 + 8;
    const height = rows.length * 16 + 8;
    const scale = Math.min(1, maxWidth / width, 350 / height);
    const escape = (text) => text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${width * scale}" height="${
      height * scale
    }" viewBox="0 0 ${width} ${height}"><g font-family="Menlo, monospace" font-size="13" fill="${
      appearance === "light" ? "#000000" : "#FFFFFF"
    }" xml:space="preserve">${rows
      .map((row, index) => {
        // AppKit strips leading spaces and ignores per-character x lists within text runs.
        return Array.from(row, (character, column) =>
          character === " " ? "" : `<text x="${4 + column * 8}" y="${index * 16 + 17}">${escape(character)}</text>`
        ).join("");
      })
      .join("")}</g></svg>`;
    // encodeURIComponent leaves parentheses unescaped, but markdown URLs cannot.
    return `![](data:image/svg+xml,${encodeURIComponent(svg).replace(/\(/g, "%28").replace(/\)/g, "%29")})`;
  });
}
