type CsvCell = string | number | null | undefined

function escapeCell(cell: CsvCell) {
  const str = cell == null ? '' : String(cell)
  return /[",\n]/.test(str) ? `"${str.replace(/"/g, '""')}"` : str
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
