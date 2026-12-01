// Natural order for pool allocation departments such as "户外销售一组",
// "户外销售二组" and "户外销售三组". Unassigned stays last.
const CHINESE_NUMERALS = ['一', '二', '三', '四', '五', '六', '七', '八', '九', '十'];

function departmentRank(label) {
  if (!label) return Number.MAX_SAFE_INTEGER;
  const arabic = String(label).match(/[0-9]+/);
  if (arabic) return Number(arabic[0]);
  for (let i = 0; i < CHINESE_NUMERALS.length; i += 1) {
    if (String(label).includes(CHINESE_NUMERALS[i])) return i + 1;
  }
  return Number.MAX_SAFE_INTEGER - 1;
}

export default function comparePoolDepartmentLabels(a, b) {
  const rankA = departmentRank(a);
  const rankB = departmentRank(b);
  if (rankA !== rankB) return rankA - rankB;
  return String(a).localeCompare(String(b));
}
