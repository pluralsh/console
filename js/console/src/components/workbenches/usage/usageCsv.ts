type CsvCell = string | number | null | undefined

// Text starting with one of these is evaluated as a formula by Excel, Sheets
// and Numbers (CSV/formula injection). Workbench and user names are
// user-controlled, so neutralize them with a leading apostrophe, which
// spreadsheets treat as a "text" marker. Numbers are written as-is.
const FORMULA_START = /^[=+\-@\t\r]/

function escapeCell(cell: CsvCell) {
  if (cell == null) return ''
  let str = String(cell)
  if (typeof cell === 'string' && FORMULA_START.test(str)) str = `'${str}`
  return /[",\n\r]/.test(str) ? `"${str.replace(/"/g, '""')}"` : str
}

export function downloadCsv(
  filename: string,
  header: string[],
  rows: CsvCell[][]
) {
  const csv = [header, ...rows]
    .map((row) => row.map(escapeCell).join(','))
    .join('\n')
  const url = URL.createObjectURL(new Blob([csv], { type: 'text/csv' }))
  const link = document.createElement('a')
  link.href = url
  link.download = filename
  link.click()
  URL.revokeObjectURL(url)
}
