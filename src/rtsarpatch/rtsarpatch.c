#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

typedef struct {
  uint8_t *data;
  size_t len;
  size_t cap;
} buf_t;

static void buf_free(buf_t *b) {
  free(b->data);
  b->data = NULL;
  b->len = b->cap = 0;
}

static int buf_reserve(buf_t *b, size_t extra) {
  if (extra > SIZE_MAX - b->len) return 0;
  size_t need = b->len + extra;
  if (need <= b->cap) return 1;
  size_t ncap = b->cap ? b->cap : 256;
  while (ncap < need) {
    if (ncap > SIZE_MAX / 2) { ncap = need; break; }
    ncap *= 2;
  }
  uint8_t *p = realloc(b->data, ncap);
  if (!p) return 0;
  b->data = p;
  b->cap = ncap;
  return 1;
}

static int buf_put(buf_t *b, const void *src, size_t n) {
  if (!buf_reserve(b, n)) return 0;
  if (n) memcpy(b->data + b->len, src, n);
  b->len += n;
  return 1;
}

static int buf_put_varint(buf_t *b, uint64_t v) {
  uint8_t tmp[10];
  size_t n = 0;
  while (v >= 0x80) {
    tmp[n++] = (uint8_t)((v & 0x7F) | 0x80);
    v >>= 7;
  }
  tmp[n++] = (uint8_t)v;
  return buf_put(b, tmp, n);
}

static int read_varint(const uint8_t *src, size_t len, size_t *pos, uint64_t *out) {
  uint64_t val = 0;
  unsigned shift = 0;
  while (*pos < len) {
    uint8_t c = src[(*pos)++];
    if (shift >= 64 || (shift == 63 && c > 1)) return 0;
    val |= (uint64_t)(c & 0x7F) << shift;
    if ((c & 0x80) == 0) {
      *out = val;
      return 1;
    }
    shift += 7;
  }
  return 0;
}

typedef struct {
  uint64_t num;
  uint64_t wt;
  uint64_t v;
  const uint8_t *raw;
  size_t raw_len;
} pb_field_t;

static int next_field(const uint8_t *src, size_t len, size_t *pos, pb_field_t *f) {
  uint64_t tag = 0;
  if (!read_varint(src, len, pos, &tag)) return 0;
  f->num = tag >> 3;
  f->wt = tag & 7;
  f->v = 0;
  f->raw = NULL;
  f->raw_len = 0;
  if (f->num == 0) return 0;
  switch (f->wt) {
    case 0:
      return read_varint(src, len, pos, &f->v);
    case 1:
      if (*pos + 8 > len) return 0;
      f->raw = src + *pos;
      f->raw_len = 8;
      *pos += 8;
      return 1;
    case 2: {
      uint64_t n = 0;
      if (!read_varint(src, len, pos, &n)) return 0;
      if (n > len - *pos) return 0;
      f->raw = src + *pos;
      f->raw_len = (size_t)n;
      *pos += (size_t)n;
      return 1;
    }
    case 5:
      if (*pos + 4 > len) return 0;
      f->raw = src + *pos;
      f->raw_len = 4;
      *pos += 4;
      return 1;
    default:
      return 0;
  }
}

static int emit_field(buf_t *dst, const pb_field_t *f) {
  if (!buf_put_varint(dst, (f->num << 3) | f->wt)) return 0;
  if (f->wt == 0) return buf_put_varint(dst, f->v);
  if (f->wt == 2) {
    if (!buf_put_varint(dst, f->raw_len)) return 0;
  }
  return buf_put(dst, f->raw, f->raw_len);
}

static int is_target_band(uint64_t band) {
  return (band >= 120 && band <= 168) || (band >= 182 && band <= 226);
}

static int patch_plimit_entry(const uint8_t *src, size_t len, uint64_t target, int noop, buf_t *out, int *changes) {
  size_t pos = 0;
  while (pos < len) {
    pb_field_t f;
    if (!next_field(src, len, &pos, &f)) return 0;
    if (!noop && f.num == 4 && f.wt == 0 && f.v > 0 && f.v < target) {
      f.v = target;
      (*changes)++;
    }
    if (!emit_field(out, &f)) return 0;
  }
  return 1;
}

static int patch_dsi_entry(const uint8_t *src, size_t len, uint64_t target, int noop, buf_t *out, int *changes) {
  size_t pos = 0;
  uint64_t dsi = 0;
  while (pos < len) {
    pb_field_t f;
    if (!next_field(src, len, &pos, &f)) return 0;
    if (f.num == 1 && f.wt == 0) dsi = f.v;
  }
  if (noop || dsi != 0) return buf_put(out, src, len);

  pos = 0;
  while (pos < len) {
    pb_field_t f;
    if (!next_field(src, len, &pos, &f)) return 0;
    if (f.num == 2 && f.wt == 2) {
      buf_t sub = {0};
      int ok = patch_plimit_entry(f.raw, f.raw_len, target, noop, &sub, changes);
      if (ok) {
        pb_field_t nf = f;
        nf.raw = sub.data;
        nf.raw_len = sub.len;
        ok = emit_field(out, &nf);
      }
      buf_free(&sub);
      if (!ok) return 0;
    } else {
      if (!emit_field(out, &f)) return 0;
    }
  }
  return 1;
}

static int patch_band_entry(const uint8_t *src, size_t len, uint64_t target, int noop, buf_t *out, int *changes, uint64_t *out_band) {
  size_t pos = 0;
  uint64_t band = 0;
  while (pos < len) {
    pb_field_t f;
    if (!next_field(src, len, &pos, &f)) return 0;
    if (f.num == 2 && f.wt == 0) band = f.v;
  }
  *out_band = band;
  if (noop || !is_target_band(band)) return buf_put(out, src, len);

  pos = 0;
  while (pos < len) {
    pb_field_t f;
    if (!next_field(src, len, &pos, &f)) return 0;
    if (f.num == 3 && f.wt == 2) {
      buf_t sub = {0};
      int ok = patch_dsi_entry(f.raw, f.raw_len, target, noop, &sub, changes);
      if (ok) {
        pb_field_t nf = f;
        nf.raw = sub.data;
        nf.raw_len = sub.len;
        ok = emit_field(out, &nf);
      }
      buf_free(&sub);
      if (!ok) return 0;
    } else {
      if (!emit_field(out, &f)) return 0;
    }
  }
  return 1;
}

static int patch_pb(const uint8_t *src, size_t len, uint64_t target, int noop, buf_t *out, int *changes, int *band_count) {
  uint8_t seen[256];
  memset(seen, 0, sizeof(seen));
  size_t pos = 0;
  *changes = 0;
  *band_count = 0;
  while (pos < len) {
    pb_field_t f;
    if (!next_field(src, len, &pos, &f)) return 0;
    if (f.num == 6 && f.wt == 2) {
      buf_t sub = {0};
      int before = *changes;
      uint64_t band = 0;
      int ok = patch_band_entry(f.raw, f.raw_len, target, noop, &sub, changes, &band);
      if (ok) {
        if (*changes > before && band < 256 && !seen[band]) {
          seen[band] = 1;
          (*band_count)++;
        }
        pb_field_t nf = f;
        nf.raw = sub.data;
        nf.raw_len = sub.len;
        ok = emit_field(out, &nf);
      }
      buf_free(&sub);
      if (!ok) return 0;
    } else {
      if (!emit_field(out, &f)) return 0;
    }
  }
  return 1;
}

static int read_file(const char *path, buf_t *out) {
  FILE *fp = fopen(path, "rb");
  if (!fp) return 0;
  uint8_t tmp[4096];
  for (;;) {
    size_t n = fread(tmp, 1, sizeof(tmp), fp);
    if (n > 0 && !buf_put(out, tmp, n)) { fclose(fp); return 0; }
    if (n < sizeof(tmp)) {
      int err = ferror(fp);
      fclose(fp);
      return !err;
    }
  }
}

static int write_file(const char *path, const uint8_t *data, size_t len) {
  FILE *fp = fopen(path, "wb");
  if (!fp) return 0;
  int ok = (len == 0 || fwrite(data, 1, len, fp) == len);
  if (fclose(fp) != 0) ok = 0;
  return ok;
}

static int unpack_stx2(const uint8_t *raw, size_t len, buf_t *pb, uint8_t flags[2]) {
  if (len < 10 || memcmp(raw, "STX2", 4) != 0) return 0;
  uint16_t ulen = (uint16_t)(raw[4] | ((uint16_t)raw[5] << 8));
  flags[0] = raw[6];
  flags[1] = raw[7];
  if (ulen == 0) return 0;
  if (!buf_reserve(pb, ulen)) return 0;

  z_stream zs;
  memset(&zs, 0, sizeof(zs));
  if (inflateInit(&zs) != Z_OK) return 0;
  zs.next_in = (Bytef *)(raw + 8);
  zs.avail_in = (uInt)(len - 8);
  zs.next_out = pb->data;
  zs.avail_out = ulen;
  int rc = inflate(&zs, Z_FINISH);
  size_t produced = zs.total_out;
  uInt leftover = zs.avail_in;
  inflateEnd(&zs);
  if (rc != Z_STREAM_END || produced != ulen || leftover != 0) return 0;
  pb->len = produced;
  return 1;
}

static int pack_stx2(const uint8_t *pb, size_t len, const uint8_t flags[2], buf_t *out) {
  if (len == 0 || len > 0xFFFF) return 0;
  uLong bound = compressBound((uLong)len);
  if (!buf_reserve(out, 8 + bound)) return 0;

  z_stream zs;
  memset(&zs, 0, sizeof(zs));
  if (deflateInit(&zs, 6) != Z_OK) return 0;
  zs.next_in = (Bytef *)pb;
  zs.avail_in = (uInt)len;
  zs.next_out = out->data + 8;
  zs.avail_out = (uInt)bound;
  int rc = deflate(&zs, Z_FINISH);
  size_t zlen = zs.total_out;
  deflateEnd(&zs);
  if (rc != Z_STREAM_END) return 0;

  memcpy(out->data, "STX2", 4);
  out->data[4] = (uint8_t)(len & 0xFF);
  out->data[5] = (uint8_t)((len >> 8) & 0xFF);
  out->data[6] = flags[0];
  out->data[7] = flags[1];
  out->len = 8 + zlen;
  return 1;
}

static int parse_target(const char *s, uint64_t *out) {
  char *end = NULL;
  unsigned long v = strtoul(s, &end, 10);
  if (!end || *end != '\0' || v < 150 || v > 260) return 0;
  *out = v;
  return 1;
}

static int verify_pair(const uint8_t *s_pb, size_t s_len, const uint8_t *p_pb, size_t p_len, uint64_t target, int *out_diffs) {
  size_t sp = 0, pp = 0;
  *out_diffs = 0;
  while (sp < s_len && pp < p_len) {
    pb_field_t sf, pf;
    if (!next_field(s_pb, s_len, &sp, &sf) || !next_field(p_pb, p_len, &pp, &pf)) return 0;
    if (sf.num != pf.num || sf.wt != pf.wt) return 0;
    if (sf.wt == 0) {
      if (sf.v != pf.v) return 0;
      continue;
    }
    if (sf.raw_len == pf.raw_len && memcmp(sf.raw, pf.raw, sf.raw_len) == 0) continue;
    if (sf.num != 6 || sf.wt != 2) return 0;

    size_t s6 = 0, p6 = 0;
    uint64_t band = 0;
    while (s6 < sf.raw_len) {
      pb_field_t t;
      if (!next_field(sf.raw, sf.raw_len, &s6, &t)) return 0;
      if (t.num == 2 && t.wt == 0) band = t.v;
    }
    if (!is_target_band(band)) return 0;

    s6 = 0;
    while (s6 < sf.raw_len && p6 < pf.raw_len) {
      pb_field_t sf6, pf6;
      if (!next_field(sf.raw, sf.raw_len, &s6, &sf6) || !next_field(pf.raw, pf.raw_len, &p6, &pf6)) return 0;
      if (sf6.num != pf6.num || sf6.wt != pf6.wt) return 0;
      if (sf6.wt == 0) { if (sf6.v != pf6.v) return 0; continue; }
      if (sf6.raw_len == pf6.raw_len && memcmp(sf6.raw, pf6.raw, sf6.raw_len) == 0) continue;
      if (sf6.num != 3 || sf6.wt != 2) return 0;

      size_t s3 = 0, p3 = 0;
      uint64_t dsi = 0;
      while (s3 < sf6.raw_len) {
        pb_field_t t;
        if (!next_field(sf6.raw, sf6.raw_len, &s3, &t)) return 0;
        if (t.num == 1 && t.wt == 0) dsi = t.v;
      }
      if (dsi != 0) return 0;

      s3 = 0;
      while (s3 < sf6.raw_len && p3 < pf6.raw_len) {
        pb_field_t sf3, pf3;
        if (!next_field(sf6.raw, sf6.raw_len, &s3, &sf3) || !next_field(pf6.raw, pf6.raw_len, &p3, &pf3)) return 0;
        if (sf3.num != pf3.num || sf3.wt != pf3.wt) return 0;
        if (sf3.wt == 0) { if (sf3.v != pf3.v) return 0; continue; }
        if (sf3.raw_len == pf3.raw_len && memcmp(sf3.raw, pf3.raw, sf3.raw_len) == 0) continue;
        if (sf3.num != 2 || sf3.wt != 2) return 0;

        size_t s2 = 0, p2 = 0;
        while (s2 < sf3.raw_len && p2 < pf3.raw_len) {
          pb_field_t sf2, pf2;
          if (!next_field(sf3.raw, sf3.raw_len, &s2, &sf2) || !next_field(pf3.raw, pf3.raw_len, &p2, &pf2)) return 0;
          if (sf2.num != pf2.num || sf2.wt != pf2.wt) return 0;
          if (sf2.wt != 0) {
            if (sf2.raw_len != pf2.raw_len || memcmp(sf2.raw, pf2.raw, sf2.raw_len) != 0) return 0;
            continue;
          }
          if (sf2.v == pf2.v) continue;
          if (sf2.num != 4 || sf2.v == 0 || sf2.v >= target || pf2.v != target) return 0;
          (*out_diffs)++;
        }
        if (s2 != sf3.raw_len || p2 != pf3.raw_len) return 0;
      }
      if (s3 != sf6.raw_len || p3 != pf6.raw_len) return 0;
    }
    if (s6 != sf.raw_len || p6 != pf.raw_len) return 0;
  }
  return sp == s_len && pp == p_len;
}

int main(int argc, char **argv) {
  if (argc < 4) {
    fprintf(stderr, "usage: rtsarpatch patch|noop|verify <in> <out> [target_tenth_dbm]\n");
    return 1;
  }
  const char *mode = argv[1];
  const char *in_path = argv[2];
  const char *out_path = argv[3];
  uint64_t target = 230;
  if (argc >= 5 && !parse_target(argv[4], &target)) {
    fprintf(stderr, "rtsarpatch: invalid target '%s' (expected 150..260)\n", argv[4]);
    return 1;
  }

  if (strcmp(mode, "verify") == 0) {
    buf_t s_raw = {0}, p_raw = {0}, s_pb = {0}, p_pb = {0};
    uint8_t sf[2], pf[2];
    int diffs = 0;
    int ok = read_file(in_path, &s_raw) && read_file(out_path, &p_raw) &&
             unpack_stx2(s_raw.data, s_raw.len, &s_pb, sf) &&
             unpack_stx2(p_raw.data, p_raw.len, &p_pb, pf) &&
             sf[0] == pf[0] && sf[1] == pf[1] &&
             verify_pair(s_pb.data, s_pb.len, p_pb.data, p_pb.len, target, &diffs);
    buf_free(&s_raw); buf_free(&p_raw); buf_free(&s_pb); buf_free(&p_pb);
    if (!ok) {
      fprintf(stderr, "rtsarpatch: verify failed\n");
      return 1;
    }
    printf("verified %d DSI0 entries at %.1f dBm\n", diffs, (double)target / 10.0);
    return 0;
  }

  int noop = (strcmp(mode, "noop") == 0);
  if (!noop && strcmp(mode, "patch") != 0) {
    fprintf(stderr, "rtsarpatch: unknown mode '%s'\n", mode);
    return 1;
  }

  buf_t raw = {0}, pb = {0}, new_pb = {0}, packed = {0}, chk_pb = {0};
  uint8_t flags[2] = {0, 0}, chk_flags[2] = {0, 0};
  int changes = 0, bands = 0, diffs = 0;

  if (!read_file(in_path, &raw)) { fprintf(stderr, "rtsarpatch: cannot read %s\n", in_path); goto fail; }
  if (!unpack_stx2(raw.data, raw.len, &pb, flags)) { fprintf(stderr, "rtsarpatch: invalid STX2 input\n"); goto fail; }
  if (!patch_pb(pb.data, pb.len, target, noop, &new_pb, &changes, &bands)) { fprintf(stderr, "rtsarpatch: protobuf parse failed\n"); goto fail; }
  if (noop) {
    if (new_pb.len != pb.len || memcmp(new_pb.data, pb.data, pb.len) != 0) {
      fprintf(stderr, "rtsarpatch: noop protobuf mismatch\n");
      goto fail;
    }
  } else {
    if (!verify_pair(pb.data, pb.len, new_pb.data, new_pb.len, target, &diffs) || diffs != changes) {
      fprintf(stderr, "rtsarpatch: internal verify failed\n");
      goto fail;
    }
  }
  if (!pack_stx2(new_pb.data, new_pb.len, flags, &packed)) { fprintf(stderr, "rtsarpatch: pack failed\n"); goto fail; }
  if (!unpack_stx2(packed.data, packed.len, &chk_pb, chk_flags) ||
      chk_flags[0] != flags[0] || chk_flags[1] != flags[1] ||
      chk_pb.len != new_pb.len || memcmp(chk_pb.data, new_pb.data, new_pb.len) != 0) {
    fprintf(stderr, "rtsarpatch: round-trip check failed\n");
    goto fail;
  }
  if (!write_file(out_path, packed.data, packed.len)) { fprintf(stderr, "rtsarpatch: cannot write %s\n", out_path); goto fail; }

  if (noop) {
    int same = (packed.len == raw.len && memcmp(packed.data, raw.data, raw.len) == 0);
    printf("noop ok: pb=%zuB stx2=%zuB byte_equal=%d\n", new_pb.len, packed.len, same);
  } else {
    printf("patched %d DSI0 entries across %d LTE/NR bands to %.1f dBm (%zuB -> %zuB)\n",
           changes, bands, (double)target / 10.0, raw.len, packed.len);
  }

  buf_free(&raw); buf_free(&pb); buf_free(&new_pb); buf_free(&packed); buf_free(&chk_pb);
  return (!noop && changes == 0) ? 2 : 0;

fail:
  buf_free(&raw); buf_free(&pb); buf_free(&new_pb); buf_free(&packed); buf_free(&chk_pb);
  return 1;
}
