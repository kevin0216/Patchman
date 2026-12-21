// Zhuyin phrase matching host test (native/zhuyin_phrases.h on bin/zhuyin-phrases.bin)
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>
#include "zhuyin_phrases.h"

static int fails, checks;

static void yes(const char *what, bool ok) {
    checks++;
    if (!ok) { fails++; printf("not ok - %s\n", what); }
}

// ================================================================================================= //
//   Helpers

static zp::Table T;

// Syllables separated by spaces into wants (the last may be a lone initial's row)
static int wants(const char *q, zp::Want *w) {
    std::vector<std::string> s;
    std::string cur;
    for (const char *p = q;; p++) {
        if (!*p || *p == ' ') { if (!cur.empty()) s.push_back(cur); cur.clear(); if (!*p) break; } else cur += *p;
    }
    for (size_t i = 0; i < s.size(); i++)
        if (!zp::parseWant(&T, s[i].c_str(), (int)s[i].size(), i + 1 == s.size(), &w[i])) return -1;
    return (int)s.size();
}

// Candidates as "text/takes", most likely first
static std::vector<std::string> phrases(const char *q, int cap = 20) {
    zp::Want w[zp::kMaxSyllables];
    std::vector<std::string> r;
    int k = wants(q, w);
    if (k < 2) return r;
    zp::Match m[200];
    int n = zp::match(&T, w, k, m, 200, cap);
    for (int i = 0; i < n; i++) r.push_back(std::string((const char *)m[i].text, m[i].len) + "/" + std::to_string(m[i].takes));
    return r;
}

static int indexOf(const std::vector<std::string> &v, const std::string &s) {
    for (size_t i = 0; i < v.size(); i++) if (v[i] == s) return (int)i;
    return -1;
}

static void show(const char *q, const std::vector<std::string> &v) {
    printf("# %s:", q);
    for (size_t i = 0; i < v.size() && i < 8; i++) printf(" %s", v[i].c_str());
    printf("\n");
}

// ================================================================================================= //
//   Tests

int main(int argc, char **argv) {
    FILE *f = fopen(argc > 1 ? argv[1] : "zhuyin-phrases.bin", "rb");
    if (!f) { printf("not ok - no table\n"); return 1; }
    std::vector<uint8_t> data;
    uint8_t buf[65536];
    size_t got;
    while ((got = fread(buf, 1, sizeof buf, f)) > 0) data.insert(data.end(), buf, buf + got);
    fclose(f);
    yes("table opens", zp::open(&T, data.data(), (uint32_t)data.size()));
    yes("damaged header refused", !zp::open(&T, (const uint8_t *)"PMPH\2\0\0\0", 8));
    zp::open(&T, data.data(), (uint32_t)data.size());

    // Every record reads to the end, as many as the header says
    {
        const uint8_t *p = T.rec, *syl, *text, *next;
        int n, tlen;
        uint32_t count = 0;
        while (zp::readRecord(&T, p, &n, &syl, &text, &tlen, &next)) { p = next; count++; }
        yes("every record reads", p == T.end && count == T.nphr);
    }

    auto tianqi = phrases("ㄊㄧㄢ ㄑㄧ");
    show("ㄊㄧㄢ ㄑㄧ", tianqi);
    yes("ㄊㄧㄢㄑㄧ: 天氣 first", !tianqi.empty() && tianqi[0] == "天氣/2");
    auto bank = phrases("ㄧㄣ ㄏㄤ");
    show("ㄧㄣ ㄏㄤ", bank);
    yes("ㄧㄣㄏㄤ: 銀行 first (Taiwan reading)", !bank.empty() && bank[0] == "銀行/2");
    auto music = phrases("ㄧㄣ ㄩㄝˋ");
    yes("ㄧㄣㄩㄝˋ: 音樂", indexOf(music, "音樂/2") >= 0 && indexOf(music, "音樂/2") < 3);
    auto qi2 = phrases("ㄊㄧㄢ ㄑㄧˊ");
    yes("ㄊㄧㄢㄑㄧˊ: not 天氣 (qì)", indexOf(qi2, "天氣/2") < 0);
    auto qi4 = phrases("ㄊㄧㄢ ㄑㄧˋ");
    yes("ㄊㄧㄢㄑㄧˋ: 天氣", indexOf(qi4, "天氣/2") == 0);
    auto row = phrases("ㄊㄧㄢ ㄑ");
    show("ㄊㄧㄢ ㄑ", row);
    yes("ㄊㄧㄢㄑ (still typing): 天氣 listed", indexOf(row, "天氣/2") >= 0);
    auto three = phrases("ㄊㄧㄢ ㄑㄧ ㄏㄣ");
    show("ㄊㄧㄢ ㄑㄧ ㄏㄣ", three);
    yes("ㄊㄧㄢㄑㄧㄏㄣ: shorter 天氣 offered", indexOf(three, "天氣/2") >= 0);
    bool order = true;
    for (size_t i = 1; i < three.size(); i++) order &= three[i - 1].back() >= three[i].back();
    yes("longer phrases before shorter", order);
    auto zhishi = phrases("ㄓ ㄕ");
    show("ㄓ ㄕ", zhishi);
    yes("ㄓㄕ: 知識 among the first", indexOf(zhishi, "知識/2") >= 0 && indexOf(zhishi, "知識/2") < 5);
    {
        zp::Want w[zp::kMaxSyllables];
        int k = wants("ㄊㄧㄢ ㄑㄧ ㄏㄣ ㄏㄠ", w);
        zp::Match m;
        int n = zp::longest(&T, w, k, &m);
        yes("longest from ㄊㄧㄢㄑㄧㄏㄣㄏㄠ: 天氣", n == 2 && std::string((const char *)m.text, m.len) == "天氣");
        k = wants("ㄏㄣ ㄏㄠ", w);
        n = zp::longest(&T, w, k, &m);
        printf("# longest ㄏㄣ ㄏㄠ: %d %s\n", n, n ? std::string((const char *)m.text, m.len).c_str() : "-");
    }
    zp::Want w;
    yes("not a syllable", !zp::parseWant(&T, "ㄍㄩ", 6, false, &w));
    yes("ㄑ alone, not last: no row", !zp::parseWant(&T, "ㄑ", 3, false, &w));
    yes("cap per bucket", phrases("ㄕ ㄕ", 3).size() <= 6);
    printf("%s - zhuyin phrases: %d checks, %d failed\n", fails ? "not ok" : "ok", checks, fails);
    return fails != 0;
}
