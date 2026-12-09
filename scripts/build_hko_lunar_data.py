#!/usr/bin/env python3
"""Build the bundled lunar-date map from Hong Kong Observatory daily tables.

Source: https://www.hko.gov.hk/en/gts/time/calendar/text/files/T{year}e.txt
The output is generated during CI and bundled into the APK, so runtime is offline.
"""
import concurrent.futures
import datetime as dt
import json
import re
import time
import urllib.request
from pathlib import Path

START_YEAR, END_YEAR = 1901, 2100
BASE = "https://www.hko.gov.hk/en/gts/time/calendar/text/files/T{year}e.txt"
MONTHS = ["", "正月", "二月", "三月", "四月", "五月", "六月",
          "七月", "八月", "九月", "十月", "冬月", "腊月"]
DAYS = ["", "初一", "初二", "初三", "初四", "初五", "初六", "初七",
        "初八", "初九", "初十", "十一", "十二", "十三", "十四", "十五",
        "十六", "十七", "十八", "十九", "二十", "廿一", "廿二", "廿三",
        "廿四", "廿五", "廿六", "廿七", "廿八", "廿九", "三十"]
ROW = re.compile(r"^(\d{4}/\d{1,2}/\d{1,2})\s+(.*?)\s+(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday)\b")

def fetch_year(year):
    url = BASE.format(year=year)
    request = urllib.request.Request(url, headers={"User-Agent": "MySchedule-LunarData/1.0"})
    last_error = None
    for attempt in range(4):
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                raw = response.read()
                try:
                    body = raw.decode("utf-8-sig")
                except UnicodeDecodeError:
                    # Older HKO calendar text files may use Big5/CP950.
                    body = raw.decode("cp950")
                return year, body
        except Exception as exc:
            last_error = exc
            time.sleep(1.5 * (attempt + 1))
    raise RuntimeError(f"Unable to download HKO {year}: {last_error}")

def parse_all_tables(downloaded):
    result = {}
    active_month = None
    active_leap = False
    per_year_counts = {}
    for year in range(START_YEAR, END_YEAR + 1):
        count = 0
        for line in downloaded[year].splitlines():
            match = ROW.match(line.strip())
            if not match:
                continue
            date_text, lunar_token = match.groups()
            date = dt.datetime.strptime(date_text, "%Y/%m/%d").date()
            token = lunar_token.strip()
            month_match = re.fullmatch(r"(\d+)(?:st|nd|rd|th)\s+Lunar\s+Month", token, re.I)
            if month_match:
                month = int(month_match.group(1))
                if not 1 <= month <= 12:
                    raise ValueError(f"Invalid lunar month in {year}: {token}")
                is_leap = month == active_month
                active_month = month
                active_leap = is_leap
                label = ("闰" if is_leap else "") + MONTHS[month]
            else:
                try:
                    day = int(token)
                except ValueError:
                    continue
                if not 1 <= day <= 30:
                    raise ValueError(f"Invalid lunar day {token} in {year}")
                label = DAYS[day]
            result[date.isoformat()] = label
            count += 1
        expected = 366 if (dt.date(year, 12, 31) - dt.date(year, 1, 1)).days == 365 else 365
        if count != expected:
            raise ValueError(f"HKO table {year}: expected {expected} dates, got {count}")
        per_year_counts[year] = count
    return result

def main():
    years = list(range(START_YEAR, END_YEAR + 1))
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        downloaded = dict(pool.map(fetch_year, years))
    all_dates = parse_all_tables(downloaded)
    first_date = dt.date(START_YEAR, 1, 1)
    end_date = dt.date(END_YEAR + 1, 1, 1)
    expected_dates = {
        (first_date + dt.timedelta(days=offset)).isoformat()
        for offset in range((end_date - first_date).days)
    }
    actual_dates = set(all_dates)
    if actual_dates != expected_dates:
        missing = sorted(expected_dates - actual_dates)
        extra = sorted(actual_dates - expected_dates)
        raise ValueError(
            f"HKO coverage mismatch: expected {len(expected_dates)} consecutive dates, "
            f"got {len(actual_dates)}; missing={missing[:5]}, extra={extra[:5]}"
        )
    checks = {
        "2027-02-05": "廿九",
        "2027-02-06": "正月",
        "2027-02-07": "初二",
        "2025-07-25": "闰六月",
        "2025-08-23": "七月",
        "2030-02-02": "三十",
        "2030-02-03": "正月",
    }
    for key, expected in checks.items():
        actual = all_dates.get(key)
        if actual != expected:
            raise ValueError(f"HKO verification failed: {key}: expected {expected}, got {actual}")
    output = Path("entry/src/main/resources/rawfile/lunar_dates.json")
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(all_dates, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(f"Generated {len(all_dates)} HKO daily lunar records ({START_YEAR}-{END_YEAR}) -> {output}")

if __name__ == "__main__":
    main()
