// Einstein core simulator (Verilator). See README.md.
#include "Veinstein_sim.h"
#include "Veinstein_sim___024root.h"
#include "verilated.h"
#include <zlib.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <set>
#include <map>
#include <algorithm>

static Veinstein_sim* top;
static uint64_t cycles = 0;
static double clk_hz = 21375000.0;

static std::string outdir = "out", wav_path, rom_path, disk_path[2], ram_dump;
static bool m256 = false, ntsc = false, border = false, diag = false;
static int language = 0, run_frames = 300, every = 0;
static std::set<int> shots, text_frames;
static bool kb_pc = false;
static uint8_t last_din = 0;
static bool text_end = false, psg_log = false, io_log = false, probe = false;
static std::string tk02_path;
static bool tk02 = false, show80 = false, m003 = false, m004 = false;
static std::set<int> text80_frames;

// ---------------------------------------------------------------- PNG
static void put32(std::vector<uint8_t>& v, uint32_t x) {
  v.push_back(x >> 24); v.push_back(x >> 16); v.push_back(x >> 8); v.push_back(x);
}
static void chunk(FILE* f, const char* type, const std::vector<uint8_t>& data) {
  std::vector<uint8_t> b; put32(b, data.size());
  b.insert(b.end(), type, type + 4); b.insert(b.end(), data.begin(), data.end());
  uint32_t crc = crc32(0, b.data() + 4, b.size() - 4);
  put32(b, crc); fwrite(b.data(), 1, b.size(), f);
}
static bool write_png(const std::string& path, int w, int h, const std::vector<uint8_t>& rgb, int stride) {
  FILE* f = fopen(path.c_str(), "wb"); if (!f) return false;
  static const uint8_t sig[8] = {137, 80, 78, 71, 13, 10, 26, 10}; fwrite(sig, 1, 8, f);
  std::vector<uint8_t> ihdr; put32(ihdr, w); put32(ihdr, h);
  ihdr.push_back(8); ihdr.push_back(2); ihdr.push_back(0); ihdr.push_back(0); ihdr.push_back(0);
  chunk(f, "IHDR", ihdr);
  std::vector<uint8_t> raw; raw.reserve((w * 3 + 1) * h);
  for (int y = 0; y < h; y++) { raw.push_back(0); raw.insert(raw.end(), &rgb[y * stride * 3], &rgb[y * stride * 3] + w * 3); }
  uLongf zl = compressBound(raw.size()); std::vector<uint8_t> z(zl);
  compress2(z.data(), &zl, raw.data(), raw.size(), 6); z.resize(zl);
  chunk(f, "IDAT", z); chunk(f, "IEND", {}); fclose(f); return true;
}

// ---------------------------------------------------------------- video
// The active picture as the scaler gets it: ce_pix pulses while neither blank
// is set; a line ends at the start of HBlank, a frame at the start of VSync.
static const int FB_W = 800, FB_H = 640;
static std::vector<uint8_t> fb(FB_W * FB_H * 3);
static int vx = 0, vy = 0, line_w = 0, max_w = 0, frame = 0;
static std::map<int, int> widths;          // line width -> count, this frame
static bool prev_hb = true, prev_vs = false, line_px = false;
static uint64_t frame_start = 0, last_frame_len = 0;

// ---------------------------------------------------------------- PS/2
// PS/2 set-2 codes for the keys rtl/keyboard.sv maps. Typed as the Einstein
// keyboard has them: Shift+2 is ", Shift+8 is (, Shift+9 is ).
struct PS2 { uint8_t code; bool ext, press; };
struct Sched { int frame; PS2 ev; };
static std::vector<Sched> sched;
static int ps2_toggle = 0;

static bool char_code(char c, uint8_t& code, bool& shift) {
  static const uint8_t lc[26] = {0x1C,0x32,0x21,0x23,0x24,0x2B,0x34,0x33,0x43,0x3B,0x42,0x4B,0x3A,
                                 0x31,0x44,0x4D,0x15,0x2D,0x1B,0x2C,0x3C,0x2A,0x1D,0x22,0x35,0x1A};
  static const uint8_t dc[10] = {0x45,0x16,0x1E,0x26,0x25,0x2E,0x36,0x3D,0x3E,0x46};
  shift = false;
  if (c >= 'A' && c <= 'Z') { code = lc[c - 'A']; return true; }
  if (c >= 'a' && c <= 'z') { code = lc[c - 'a']; return true; }
  if (c >= '0' && c <= '9') { code = dc[c - '0']; return true; }
  switch (c) {
    case ' ': code = 0x29; return true;
    case '\n': code = 0x5A; return true;
    case '"': code = 0x1E; shift = true; return true;
    case '!': code = 0x16; shift = true; return true;
    case '(': code = 0x3E; shift = true; return true;
    case ')': code = 0x46; shift = true; return true;
    case ',': code = 0x41; return true;
    case '.': code = 0x49; return true;
    case '/': code = 0x4A; return true;
    case ';': code = 0x4C; return true;
    case '-': code = 0x4E; return true;
  }
  return false;
}
static bool key_name(const std::string& n, uint8_t& code, bool& ext) {
  static const std::map<std::string, std::pair<uint8_t, bool>> k = {
    {"enter",{0x5A,0}},{"space",{0x29,0}},{"esc",{0x76,0}},{"bs",{0x66,0}},{"tab",{0x0D,0}},
    {"break",{0x7E,0}},{"ctrl",{0x14,0}},{"shift",{0x12,0}},{"graph",{0x11,0}},{"alpha",{0x58,0}},
    {"f0",{0x01,0}},{"f1",{0x05,0}},{"f2",{0x06,0}},{"f3",{0x04,0}},{"f4",{0x0C,0}},{"f5",{0x03,0}},
    {"f6",{0x0B,0}},{"f7",{0x83,0}},{"up",{0x75,1}},{"down",{0x72,1}},{"left",{0x6B,1}},{"right",{0x74,1}}};
  auto it = k.find(n); if (it == k.end()) return false;
  code = it->second.first; ext = it->second.second; return true;
}
// "text@frame": type text from that frame on; "\n" is Return; {ctrl+break}
// style chords hold the keys together for 4 frames.
static void schedule_text(int f, const std::string& t) {
  for (size_t i = 0; i < t.size(); i++) {
    if (t[i] == '{') {
      size_t e = t.find('}', i); std::string chord = t.substr(i + 1, e - i - 1); i = e;
      std::vector<PS2> keys; size_t p = 0;
      while (p <= chord.size()) {
        size_t q = chord.find('+', p); if (q == std::string::npos) q = chord.size();
        uint8_t code; bool ext;
        std::string n = chord.substr(p, q - p); bool sh;
        if (n.size() == 3 && n[0] == 'x') keys.push_back({(uint8_t)strtol(n.c_str() + 1, nullptr, 16), false, true});
        else if (n.size() == 4 && n[0] == 'e') keys.push_back({(uint8_t)strtol(n.c_str() + 2, nullptr, 16), true, true});
        else if (key_name(n, code, ext)) keys.push_back({code, ext, true});
        else if (n.size() == 1 && char_code(n[0], code, sh)) keys.push_back({code, false, true});
        else fprintf(stderr, "unknown key %s\n", chord.substr(p, q - p).c_str());
        p = q + 1;
      }
      for (size_t j = 0; j < keys.size(); j++) sched.push_back({f + (int)j, keys[j]});
      // released in reverse order, a frame apart: the MOS reads CTRL when BREAK
      // is released, so Ctrl-BREAK needs CTRL still down then
      for (size_t j = keys.size(); j-- > 0;) sched.push_back({f + 6 + (int)(keys.size() - 1 - j), {keys[j].code, keys[j].ext, false}});
      f += 9;
      continue;
    }
    char c = t[i];
    if (c == '\\' && i + 1 < t.size() && t[i + 1] == 'n') { c = '\n'; i++; }
    uint8_t code; bool shift;
    if (!char_code(c, code, shift)) { fprintf(stderr, "cannot type '%c'\n", c); continue; }
    if (shift) sched.push_back({f, {0x12, false, true}});
    sched.push_back({f + 1, {code, false, true}});
    sched.push_back({f + 4, {code, false, false}});
    if (shift) sched.push_back({f + 5, {0x12, false, false}});
    f += 7;
  }
}
static void send_key(const PS2& k) {
  ps2_toggle ^= 1;
  top->ps2_key = (ps2_toggle << 10) | (k.press << 9) | (k.ext << 8) | k.code;
}

// ---------------------------------------------------------------- files
static std::vector<uint8_t> read_file(const std::string& p) {
  std::vector<uint8_t> d; FILE* f = fopen(p.c_str(), "rb");
  if (!f) { fprintf(stderr, "cannot open %s\n", p.c_str()); exit(1); }
  fseek(f, 0, SEEK_END); d.resize(ftell(f)); fseek(f, 0, SEEK_SET);
  if (fread(d.data(), 1, d.size(), f) != d.size()) { fprintf(stderr, "short read %s\n", p.c_str()); exit(1); }
  fclose(f); return d;
}

// ---------------------------------------------------------------- TK02 video
// The 80-column picture on clk_vid: tk02_ce_pix per dot, a line is the dots
// with tk02_de, a frame ends at the start of tk02_vsync.
static const int FB80_W = 800, FB80_H = 320;
static std::vector<uint8_t> fb80(FB80_W * FB80_H * 3), fb80_last(FB80_W * FB80_H * 3);
static int x80 = 0, y80 = 0, w80 = 0, last_w80 = 0, last_h80 = 0, frames80 = 0;
static bool prev_vs80 = false;
static uint64_t vid_cycles = 0, frame80_start = 0, last_frame80_len = 0;
static bool prev_hb80 = true, line80_px = false;
static void vid_sample() {
  vid_cycles++;
  if (!top->tk02_ce_pix) return;
  // as the scaler gets it: dots while neither blank is set, a line ends at
  // the start of HBlank, a frame at the start of VSync
  bool hb = top->tk02_hblank, vb = top->tk02_vblank;
  if (!hb && !vb) {
    if (x80 < FB80_W && y80 < FB80_H) {
      uint8_t* p = &fb80[(y80 * FB80_W + x80) * 3];
      uint8_t v = (top->tk02_video && top->tk02_de) ? 0xFF : 0x00; p[0] = v; p[1] = v; p[2] = v;
    }
    x80++; line80_px = true;
  }
  if (hb && !prev_hb80) {
    if (line80_px) { w80 = std::max(w80, x80); y80++; }
    x80 = 0; line80_px = false;
  }
  prev_hb80 = hb;
  bool vs = top->tk02_vsync;
  if (vs && !prev_vs80) {
    if (y80) { fb80_last = fb80; last_w80 = w80; last_h80 = y80; }
    std::fill(fb80.begin(), fb80.end(), 0);
    last_frame80_len = vid_cycles - frame80_start; frame80_start = vid_cycles;
    x80 = 0; y80 = 0; w80 = 0; frames80++;
  }
  prev_vs80 = vs;
}

static void tick() {
  if (!tk02) {
    top->clk_sys = 0; top->eval();
    top->clk_sys = 1; top->eval();
  } else {
    // clk_vid = 3 x clk_sys, both rising together (clk_sys falls between
    // the second and third clk_vid rises, close enough: nothing uses it)
    for (int k = 0; k < 3; k++) {
      top->clk_vid = 0; top->eval();
      top->clk_vid = 1;
      if (k == 0) top->clk_sys = 1;
      if (k == 2) top->clk_sys = 0;
      top->eval();
      vid_sample();
    }
  }
  cycles++;
}

// TK02 text: the card's RAM from the 6845's start address, R1 x R6.
static void print_text80(int f) {
  auto* r = top->rootp;
  auto& ram = r->einstein_sim__DOT__tatung__DOT__tk02__DOT__ram;
  int start = (r->einstein_sim__DOT__tatung__DOT__tk02__DOT__crtc__DOT__R12_start_addr_h << 8) |
              r->einstein_sim__DOT__tatung__DOT__tk02__DOT__crtc__DOT__R13_start_addr_l;
  int cols = r->einstein_sim__DOT__tatung__DOT__tk02__DOT__crtc__DOT__R1_h_displayed;
  int rows = r->einstein_sim__DOT__tatung__DOT__tk02__DOT__crtc__DOT__R6_v_displayed;
  printf("---- frame %d TK02 text (start %04X, %d x %d)\n", f, start, cols, rows);
  for (int y = 0; y < rows && y < 32; y++) {
    std::string line;
    for (int x = 0; x < cols && x < 128; x++) { uint8_t c = ram[(start + y * cols + x) & 0x7FF] & 0x7F; line += (c >= 32 && c < 127) ? (char)c : ' '; }
    while (!line.empty() && line.back() == ' ') line.pop_back();
    printf("|%s\n", line.c_str());
  }
}

// ---------------------------------------------------------------- mouse
// --mouse DX,DY,BUTTONS,N@F: N PS/2 packets, one per frame from frame F.
struct MouseEv { int frame, dx, dy, btn; };
static std::vector<MouseEv> mouse_ev;
static int mouse_toggle = 0;
static void send_mouse(const MouseEv& m) {
  mouse_toggle ^= 1;
  uint32_t b0 = (m.btn & 7) | 8 | (m.dx < 0 ? 0x10 : 0) | (m.dy < 0 ? 0x20 : 0);
  top->ps2_mouse = ((uint32_t)mouse_toggle << 24) | ((uint32_t)(m.dy & 0xFF) << 16) | ((uint32_t)(m.dx & 0xFF) << 8) | b0;
}

// ---------------------------------------------------------------- SD (hps_io)
static std::vector<uint8_t> vd_img[2];
static int sd_state = 0, sd_cnt = 0, sd_addr = 0, sd_vd = 0;
static uint32_t sd_lba_r = 0;
static bool sd_is_wr = false;
static uint64_t sd_reads = 0, sd_writes = 0;
static void sd_step() {
  top->sd_buff_wr = 0;
  switch (sd_state) {
    case 0:
      for (int v = 0; v < 2; v++) {
        if (((top->sd_rd >> v) & 1) || ((top->sd_wr >> v) & 1)) {
          sd_vd = v; sd_is_wr = (top->sd_wr >> v) & 1;
          sd_lba_r = top->sd_lba[v];
          sd_cnt = 40; sd_state = 1;
          if (sd_is_wr) sd_writes++; else sd_reads++;
          break;
        }
      }
      break;
    case 1:
      if (--sd_cnt == 0) { top->sd_ack = 1 << sd_vd; sd_addr = 0; sd_cnt = 0; sd_state = 2; }
      break;
    case 2: {
      if (++sd_cnt < 4) {
        if (sd_is_wr && sd_cnt == 1) top->sd_buff_addr = sd_addr;
        break;
      }
      sd_cnt = 0;
      std::vector<uint8_t>& img = vd_img[sd_vd];
      size_t off = (size_t)sd_lba_r * 512 + sd_addr;
      if (sd_is_wr) {
        uint8_t b = (top->sd_buff_din >> (8 * sd_vd)) & 0xFF;
        if (off < img.size()) img[off] = b;
      } else {
        top->sd_buff_addr = sd_addr;
        top->sd_buff_dout = off < img.size() ? img[off] : 0;
        top->sd_buff_wr = 1;
      }
      if (++sd_addr == 512) { sd_state = 3; sd_cnt = 8; }
      break;
    }
    case 3:
      if (--sd_cnt == 0) { top->sd_ack = 0; sd_state = 4; sd_cnt = 8; }
      break;
    case 4:
      if (--sd_cnt == 0) sd_state = 0;
      break;
  }
}
static void mount(int vd, const std::vector<uint8_t>& d) {
  vd_img[vd] = d;
  top->img_size = d.size(); top->img_readonly = 0; top->img_mounted = 1 << vd;
  for (int i = 0; i < 64; i++) tick();
  top->img_mounted = 0;
  for (int i = 0; i < 16; i++) tick();
}

// ---------------------------------------------------------------- WAV
static std::vector<int16_t> wav;
static void write_wav(const std::string& p, int rate) {
  FILE* f = fopen(p.c_str(), "wb"); if (!f) return;
  auto w32 = [&](uint32_t x) { fwrite(&x, 4, 1, f); };
  auto w16 = [&](uint16_t x) { fwrite(&x, 2, 1, f); };
  fwrite("RIFF", 1, 4, f); w32(36 + wav.size() * 2); fwrite("WAVEfmt ", 1, 8, f);
  w32(16); w16(1); w16(1); w32(rate); w32(rate * 2); w16(2); w16(16);
  fwrite("data", 1, 4, f); w32(wav.size() * 2); fwrite(wav.data(), 2, wav.size(), f); fclose(f);
}

// ---------------------------------------------------------------- text screen
// TC-01: the TMS9129's name table in text mode (40 x 24, R#2 x 400h).
#define VRAM(a) top->rootp->einstein_sim__DOT__tatung__DOT__vram_lo__DOT__mem[(a)]
static void print_text(int f) {
  if (m256) { printf("frame %d: (text dump: TC-01 only)\n", f); return; }
  auto& reg = top->rootp->einstein_sim__DOT__tatung__DOT__vdp18__DOT__cpu_io_b__DOT__ctrl_reg_q;
  if (!(reg[1] & 0x10)) {   // M1: text mode. The MOS draws its text in Graphics II.
    printf("frame %d: VDP not in text mode (R0 %02X R1 %02X): see the PNG\n", f, reg[0], reg[1]);
    return;
  }
  int nt = (reg[2] & 0x0F) * 0x400;
  printf("---- frame %d text (name table %04X; R0-7", f, nt);
  for (int i = 0; i < 8; i++) printf(" %02X", top->rootp->einstein_sim__DOT__tatung__DOT__vdp18__DOT__cpu_io_b__DOT__ctrl_reg_q[i]);
  printf(")\n");
  for (int y = 0; y < 24; y++) {
    char line[41];
    for (int x = 0; x < 40; x++) { uint8_t c = VRAM(nt + y * 40 + x) & 0x7F; line[x] = (c >= 32 && c < 127) ? c : ' '; }
    line[40] = 0;
    int n = 40; while (n > 0 && line[n - 1] == ' ') line[--n] = 0;
    printf("|%s\n", line);
  }
}

static void usage() {
  printf("Veinstein_sim [options]\n"
         "  --256            Einstein 256 (default TC-01)\n"
         "  --ntsc           60 Hz (TC-01 VDP; 256 DIP 1)\n"
         "  --border         TC-01 border on\n"
         "  --diag           diagnostic ROM\n"
         "  --hold MS        keep the machine in reset MS ms after mounting (lets the FDC finish scanning the image)\n"
         "  --diag-at F      at frame F: diagnostic ROM on and reset (as OSD Apply and reset)\n"
         "  --pc-keys        PC keyboard layout (symbolic)\n"
         "  --lang N         256 language DIP (0-3)\n"
         "  --rom FILE       Load ROM (the MOS of the model)\n"
         "  --disk FILE      drive 0   --disk1 FILE  drive 1\n"
         "  --type TEXT@F    type TEXT from frame F (\\n = Return, {ctrl+break} chords)\n"
         "  --frames N       run N frames (default 300)\n"
         "  --shots A,B,..   PNG of these frames   --every N  every Nth frame\n"
         "  --text F         print the TC-01 text screen at frame F (repeatable)\n"
         "  --text-end       print it at the end\n"
         "  --wav FILE       audio, 48 kHz mono\n"
         "  --psg-log        log PSG register writes\n"
         "  --io-log         log I/O writes (not the VDP) and FDC/drive reads\n"
         "  --ram-dump FILE  the 64 KB of RAM at the end\n"
         "  --outdir DIR     PNGs (default out)\n"
         "  --tk02 FILE      fit the TK02 80-column card with this character ROM\n"
         "  --m003           TK02 link M003: start in 80 columns   --m004  normal Einstein characters\n"
         "  --show80         PNG shots show the TK02's screen (the last whole 80-column frame)\n"
         "  --text80 F       print the TK02 text screen at frame F (repeatable)\n"
         "  --mouse DX,DY,B,N@F  N mouse packets (PS/2 counts, dy up, B bit0 left bit1 right), one a frame from F\n");
}

static int diag_at = -1, hold_ms = 0;

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  std::vector<std::pair<int, std::string>> typed;
  for (int i = 1; i < argc; i++) {
    std::string a = argv[i];
    auto next = [&]() { if (i + 1 >= argc) { usage(); exit(1); } return std::string(argv[++i]); };
    if (a == "--256") m256 = true;
    else if (a == "--ntsc") ntsc = true;
    else if (a == "--border") border = true;
    else if (a == "--diag") diag = true;
    else if (a == "--hold") hold_ms = atoi(next().c_str());
    else if (a == "--diag-at") diag_at = atoi(next().c_str());
    else if (a == "--lang") language = atoi(next().c_str());
    else if (a == "--rom") rom_path = next();
    else if (a == "--disk") disk_path[0] = next();
    else if (a == "--disk1") disk_path[1] = next();
    else if (a == "--type") { std::string t = next(); size_t at = t.rfind('@');
      typed.push_back({at == std::string::npos ? 100 : atoi(t.c_str() + at + 1), t.substr(0, at)}); }
    else if (a == "--frames") run_frames = atoi(next().c_str());
    else if (a == "--shots") { std::string s = next(); size_t p = 0;
      while (p < s.size()) { shots.insert(atoi(s.c_str() + p)); p = s.find(',', p); if (p == std::string::npos) break; p++; } }
    else if (a == "--every") every = atoi(next().c_str());
    else if (a == "--text") text_frames.insert(atoi(next().c_str()));
    else if (a == "--text-end") text_end = true;
    else if (a == "--wav") wav_path = next();
    else if (a == "--psg-log") psg_log = true;
    else if (a == "--io-log") io_log = true;
    else if (a == "--probe") probe = true;
    else if (a == "--pc-keys") kb_pc = true;
    else if (a == "--ram-dump") ram_dump = next();
    else if (a == "--outdir") outdir = next();
    else if (a == "--tk02") { tk02_path = next(); tk02 = true; }
    else if (a == "--m003") m003 = true;
    else if (a == "--m004") m004 = true;
    else if (a == "--show80") show80 = true;
    else if (a == "--text80") text80_frames.insert(atoi(next().c_str()));
    else if (a == "--mouse") { std::string t = next(); int dx = 0, dy = 0, b = 0, n = 1, f = 100;
      sscanf(t.c_str(), "%d,%d,%d,%d@%d", &dx, &dy, &b, &n, &f);
      for (int k = 0; k < n; k++) mouse_ev.push_back({f + k, dx, dy, b}); }
    else if (a == "--help" || a == "-h") { usage(); return 0; }
    else if (a[0] == '+') ;
    else { fprintf(stderr, "unknown option %s\n", a.c_str()); usage(); return 1; }
  }
  if (system(("mkdir -p '" + outdir + "'").c_str())) {}
  clk_hz = m256 ? 21477270.0 : 21375000.0;

  top = new Veinstein_sim;
  top->m256 = m256; top->pal = !ntsc; top->border = border; top->diagnostic = diag; top->kb_pc = kb_pc;
  top->language = language;
  top->tk02_en = tk02; top->tk02_m003 = m003; top->tk02_m004 = m004;
  top->reset = 1;
  for (int i = 0; i < 200; i++) tick();
  if (tk02) {
    auto d = read_file(tk02_path);
    for (size_t a = 0; a < d.size() && a < 0x2000; a++) {
      top->tk02_rom_wr = 1; top->tk02_rom_addr = a; top->tk02_rom_data = d[a]; tick();
    }
    top->tk02_rom_wr = 0;
    printf("TK02 character ROM %s: %zu bytes\n", tk02_path.c_str(), d.size());
  }
  std::sort(mouse_ev.begin(), mouse_ev.end(), [](const MouseEv& a, const MouseEv& b) { return a.frame < b.frame; });
  size_t mouse_i = 0;

  if (!rom_path.empty()) {
    auto d = read_file(rom_path);
    for (size_t a = 0; a < d.size() && a < 0x4000; a++) {
      top->rom_wr = 1; top->rom_waddr = a; top->rom_wdata = d[a]; tick();
    }
    top->rom_wr = 0; top->rom_8k = d.size() <= 0x2000;
    printf("ROM %s: %zu bytes%s\n", rom_path.c_str(), d.size(), d.size() <= 0x2000 ? " (8K, mirrored)" : "");
  }
  for (int d = 0; d < 2; d++) if (!disk_path[d].empty()) mount(d, read_file(disk_path[d]));
  for (auto& t : typed) schedule_text(t.first, t.second);
  std::sort(sched.begin(), sched.end(), [](const Sched& a, const Sched& b) { return a.frame < b.frame; });
  size_t sched_i = 0;

  for (int i = 0; i < 200; i++) tick();
  for (uint64_t i = 0, n = (uint64_t)(clk_hz * hold_ms / 1000); i < n; i++) { tick(); sd_step(); }
  top->reset = 0;

  const double wav_rate = 48000.0;
  double wav_acc = 0; const double wav_step = wav_rate / clk_hz;
  uint8_t psg_addr = 0;
  bool prev_psg_wr = false;
  uint64_t ps2_wait = 0;

  while (frame < run_frames) {
    if (diag_at >= 0 && frame == diag_at) {
      diag_at = -1; top->diagnostic = 1; top->reset = 1;
      for (int i = 0; i < 2000; i++) tick();
      top->reset = 0;
      printf("f%d: diagnostic on, reset\n", frame);
    }
    tick();
    sd_step();

    if (tk02) { static int pa = -1; if (top->auto80 != pa) { pa = top->auto80; printf("f%d: Display Auto -> %s\n", frame, pa ? "80-column" : "colour"); } }
    if (mouse_i < mouse_ev.size() && mouse_ev[mouse_i].frame <= frame) send_mouse(mouse_ev[mouse_i++]);

    // keys scheduled for this frame, a few ms apart
    if (sched_i < sched.size() && sched[sched_i].frame <= frame && cycles >= ps2_wait) {
      send_key(sched[sched_i].ev); sched_i++; ps2_wait = cycles + (uint64_t)(clk_hz / 200);
    }

    if (!wav_path.empty()) {
      wav_acc += wav_step;
      if (wav_acc >= 1.0) { wav_acc -= 1.0; wav.push_back((int16_t)((int)top->sound * 32 - 16384)); }
    }

    if (psg_log) {
      // PSG: bdir = port 02h/03h write; bc1 = A0 low (address latch)
      auto* r = top->rootp;
      bool wr = !r->einstein_sim__DOT__tatung__DOT__PSG_n && !r->einstein_sim__DOT__tatung__DOT__wr_n;
      if (wr && !prev_psg_wr) {
        uint8_t d = r->einstein_sim__DOT__tatung__DOT__cpu_dout;
        if (!(r->einstein_sim__DOT__tatung__DOT__cpu_addr & 1)) psg_addr = d;
        else printf("psg f%d c%llu R%d=%02X\n", frame, (unsigned long long)cycles, psg_addr & 15, d);
      }
      prev_psg_wr = wr;
    }

    if (probe) {
      auto* r = top->rootp;
      static uint8_t p2, p3, pi, pr, ps; static long n2, n3, ni, nr, ns;
      uint8_t z2 = r->einstein_sim__DOT__tatung__DOT__ctc__DOT__ch2__DOT__zc_to;
      uint8_t z3 = r->einstein_sim__DOT__tatung__DOT__ctc__DOT__ch3__DOT__zc_to;
      uint8_t q3 = r->einstein_sim__DOT__tatung__DOT__ctc__DOT__ch3__DOT__int_req;
      uint8_t s3 = r->einstein_sim__DOT__tatung__DOT__ctc__DOT__ch3__DOT__int_srv;
      uint8_t in = !r->einstein_sim__DOT__tatung__DOT__int_n;
      n2 += z2 && !p2; n3 += z3 && !p3; nr += q3 && !pr; ns += s3 && !ps; ni += in && !pi;
      p2 = z2; p3 = z3; pr = q3; ps = s3; pi = in;
      static int lastf = -1;
      if (frame != lastf && frame % 25 == 0) {
        lastf = frame;
        printf("probe f%d ch2_zc %ld ch3_zc %ld ch3_req %ld ch3_srv %ld (now %d) cpu_int %ld int_n %d ch3_cnt %02X\n", frame, n2, n3, nr, ns, s3, ni,
               r->einstein_sim__DOT__tatung__DOT__int_n, r->einstein_sim__DOT__tatung__DOT__ctc__DOT__ch3__DOT__tc_cnt);
      }
    }
    if (io_log) {
      auto* r = top->rootp;
      static bool prev_io = false;
      uint16_t a = r->einstein_sim__DOT__tatung__DOT__cpu_addr;
      bool io = !r->einstein_sim__DOT__tatung__DOT__iorq_n && r->einstein_sim__DOT__tatung__DOT__m1_n &&
                (!r->einstein_sim__DOT__tatung__DOT__wr_n || !r->einstein_sim__DOT__tatung__DOT__rd_n);
      if (io && !prev_io && (a & 0xF8) != 0x08) {
        bool w = !r->einstein_sim__DOT__tatung__DOT__wr_n;
        if (w) printf("io f%d W %02X=%02X pc~%04X\n", frame, a & 0xFF, r->einstein_sim__DOT__tatung__DOT__cpu_dout, 0);
      }
      // reads: the value at the end of the access, except the FDC data port
      static uint16_t ra = 0; static bool prd = false;
      bool rd = io && !r->einstein_sim__DOT__tatung__DOT__rd_n;
      if (rd) ra = a;
      if (!rd && prd && (ra & 0xF8) != 0x08 && ((ra & 0xFF) != 0x1B || getenv("IO_LOG_DATA")))
        printf("io f%d R %02X=%02X\n", frame, ra & 0xFF, last_din);
      if (rd) last_din = r->einstein_sim__DOT__tatung__DOT__cpu_din;
      prd = rd;
      prev_io = io;
    }

    // video
    bool hb = top->hb, vb = top->vb, vs = top->vs;
    if (top->ce_pix && !hb && !vb) {
      if (vx < FB_W && vy < FB_H) { uint8_t* p = &fb[(vy * FB_W + vx) * 3]; p[0] = top->r; p[1] = top->g; p[2] = top->b; }
      vx++; line_px = true;
    }
    if (hb && !prev_hb) {
      if (line_px) { widths[vx]++; max_w = std::max(max_w, vx); vy++; }
      vx = 0; line_px = false;
    }
    prev_hb = hb;
    if (vs && !prev_vs) {
      int h = vy, w = max_w;
      last_frame_len = cycles - frame_start; frame_start = cycles;
      bool shot = shots.count(frame) || (every && frame % every == 0 && frame);
      if (shot && show80) {
        char name[64]; snprintf(name, sizeof name, "/frame80_%05d.png", frame);
        if (last_w80 && last_h80) {
          write_png(outdir + name, std::min(last_w80, FB80_W), std::min(last_h80, FB80_H), fb80_last, FB80_W);
          printf("frame %d: TK02 %dx%d, %.3f Hz -> %s%s\n", frame, last_w80, last_h80,
                 last_frame80_len ? clk_hz * 3 / last_frame80_len : 0.0, outdir.c_str(), name);
        } else printf("frame %d: TK02 no picture (%d frames)\n", frame, frames80);
      } else if (shot && w && h) {
        char name[64]; snprintf(name, sizeof name, "/frame_%05d.png", frame);
        write_png(outdir + name, std::min(w, FB_W), std::min(h, FB_H), fb, FB_W);
        printf("frame %d: %dx%d, %.3f Hz -> %s%s\n", frame, w, h, clk_hz / last_frame_len, outdir.c_str(), name);
      }
      if (text_frames.count(frame)) print_text(frame);
      if (text80_frames.count(frame) && tk02) print_text80(frame);
      std::fill(fb.begin(), fb.end(), 0);
      widths.clear(); max_w = 0; vy = 0; vx = 0;
      frame++;
    }
    prev_vs = vs;
  }
  if (text_end) print_text(frame);
  if (!ram_dump.empty()) {
    FILE* f = fopen(ram_dump.c_str(), "wb");
    for (int a = 0; a < 65536; a++) { uint8_t b = top->rootp->einstein_sim__DOT__tatung__DOT__ram__DOT__mem[a]; fwrite(&b, 1, 1, f); }
    fclose(f);
  }
  printf("done: %d frames, %llu cycles, SD %llu reads %llu writes, last frame %.3f Hz\n", frame,
         (unsigned long long)cycles, (unsigned long long)sd_reads, (unsigned long long)sd_writes,
         last_frame_len ? clk_hz / last_frame_len : 0.0);
  if (!wav_path.empty()) write_wav(wav_path, (int)wav_rate);
  top->final(); delete top;
  return 0;
}
