# Summarise $DATA/bandhist per LTE band (used by the API's band_hist action).
# Input lines: epoch earfcn rsrp rsrq sinr dstate rx_Bps tx_Bps ; -v since=<epoch>
# Output: {json},{json}...|total_minutes|offline_minutes
function band(e) {
  if (e == "-" || e == "") return 0
  e = e + 0
  if (e <= 599) return 1;  if (e <= 1199) return 2; if (e <= 1949) return 3; if (e <= 2399) return 4
  if (e <= 2649) return 5
  if (e >= 2750 && e <= 3449) return 7;   if (e >= 3450 && e <= 3799) return 8
  if (e >= 6150 && e <= 6449) return 20;  if (e >= 9210 && e <= 9659) return 28
  if (e >= 37750 && e <= 38249) return 38; if (e >= 38650 && e <= 39649) return 40
  if (e >= 39650 && e <= 41589) return 41
  return 0
}
$1 + 0 >= since + 0 {
  tot++
  if ($6 != 2) { off++; next }
  b = band($2); n[b]++
  if ($3 != "-") { rp[b] += $3; nrp[b]++ }
  if ($4 != "-") { rq[b] += $4; nrq[b]++ }
  if ($5 != "-") { sn[b] += $5; nsn[b]++ }
  dl = $7 * 8 / 1e6; ul = $8 * 8 / 1e6
  if (dl > pk[b]) pk[b] = dl
  if (ul > pu[b]) pu[b] = ul
  if (dl >= 0.5) { bs[b] += dl; nb[b]++ }
}
END {
  c = 0
  for (b in n) {
    printf "%s{\"band\":%d,\"min\":%d,", (c++ ? "," : ""), b, n[b]
    printf "\"rsrp\":%s,", (nrp[b] ? int(rp[b] / nrp[b]) : "null")
    printf "\"rsrq\":%s,", (nrq[b] ? int(rq[b] / nrq[b]) : "null")
    printf "\"sinr\":%s,", (nsn[b] ? int(sn[b] / nsn[b]) : "null")
    printf "\"peak_dl\":%.2f,\"peak_ul\":%.2f,", pk[b] + 0, pu[b] + 0
    printf "\"busy_dl\":%s}", (nb[b] ? sprintf("%.2f", bs[b] / nb[b]) : "null")
  }
  printf "|%d|%d", tot, off
}
