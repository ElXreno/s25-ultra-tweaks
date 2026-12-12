package main

import (
	"archive/tar"
	"bytes"
	"compress/flate"
	"context"
	"crypto/aes"
	"crypto/md5"
	"encoding/binary"
	"encoding/hex"
	"encoding/xml"
	"errors"
	"flag"
	"fmt"
	"hash/crc32"
	"io"
	"net/http"
	"net/http/cookiejar"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

const (
	fusHost = "https://neofussvr.sslcs.cdngc.net"
	dlHost  = "http://cloud-neofussvr.samsungmobile.com"
	fusUA   = "SMART 2.0"
)

var authKey = []byte{
	0x42, 0x2e, 0x73, 0x73, 0x36, 0x17, 0xae, 0x2b,
	0x19, 0x89, 0x40, 0xfd, 0x4e, 0x32, 0xb0, 0xa5,
}

func encryptNonce(nonce string) string {
	var buf [16]byte
	for i := range buf {
		buf[i] = '0'
	}
	copy(buf[:], nonce)
	blk, err := aes.NewCipher(authKey)
	if err != nil {
		panic(err)
	}
	var out [16]byte
	blk.Encrypt(out[:], buf[:])
	return hex.EncodeToString(out[:])
}

func logicCheck(inp, nonce string) string {
	out := make([]byte, len(nonce))
	for i := 0; i < len(nonce); i++ {
		idx := int(nonce[i] & 0xF)
		if idx < len(inp) {
			out[i] = inp[idx]
		} else {
			out[i] = '.'
		}
	}
	return string(out)
}

func decryptECB(key, src []byte) ([]byte, error) {
	if len(src)%aes.BlockSize != 0 {
		return nil, fmt.Errorf("ciphertext length %d not multiple of 16", len(src))
	}
	blk, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	dst := make([]byte, len(src))
	for i := 0; i < len(src); i += aes.BlockSize {
		blk.Decrypt(dst[i:i+aes.BlockSize], src[i:i+aes.BlockSize])
	}
	return dst, nil
}

type fusClient struct {
	http  *http.Client
	mu    sync.RWMutex
	nonce string
	auth  string
}

func newFusClient(workers int) *fusClient {
	jar, _ := cookiejar.New(nil)
	tr := &http.Transport{
		MaxIdleConns:          workers + 8,
		MaxIdleConnsPerHost:   workers + 8,
		MaxConnsPerHost:       workers + 8,
		DisableCompression:    true,
		IdleConnTimeout:       90 * time.Second,
		ResponseHeaderTimeout: 60 * time.Second,
	}
	return &fusClient{
		http: &http.Client{Transport: tr, Jar: jar, Timeout: 0},
	}
}

func (c *fusClient) authHeader() string {
	c.mu.RLock()
	n, a := c.nonce, c.auth
	c.mu.RUnlock()
	return fmt.Sprintf(`FUS nonce="%s", signature="%s", nc="", type="", realm="", newauth="1"`, n, a)
}

func (c *fusClient) post(ctx context.Context, path, body string) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, fusHost+"/"+path, strings.NewReader(body))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", c.authHeader())
	req.Header.Set("User-Agent", fusUA)
	resp, err := c.http.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(resp.Body)
	if err != nil {
		return nil, err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, fmt.Errorf("POST %s: HTTP %d: %s", path, resp.StatusCode, string(data))
	}
	n := resp.Header.Get("NONCE")
	if n == "" {
		n = resp.Header.Get("nonce")
	}
	if n != "" {
		c.mu.Lock()
		if n != c.nonce {
			c.nonce = n
			c.auth = encryptNonce(n)
		}
		c.mu.Unlock()
	}
	return data, nil
}

func (c *fusClient) getRange(ctx context.Context, url string, start, end int64) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", c.authHeader())
	req.Header.Set("User-Agent", fusUA)
	req.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", start, end))
	resp, err := c.http.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if start > 0 && resp.StatusCode != http.StatusPartialContent {
		return nil, fmt.Errorf("HTTP %d (expected 206) for range %d-%d", resp.StatusCode, start, end)
	}
	if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusPartialContent {
		return nil, fmt.Errorf("HTTP %d for range %d-%d", resp.StatusCode, start, end)
	}
	want := end - start + 1
	buf := make([]byte, want)
	_, err = io.ReadFull(resp.Body, buf)
	if err != nil {
		return nil, fmt.Errorf("short read for range %d-%d: %w", start, end, err)
	}
	return buf, nil
}

func parseFUSKV(xmlData []byte) (map[string]string, error) {
	dec := xml.NewDecoder(bytes.NewReader(xmlData))
	kv := map[string]string{}
	var stack []string
	var status string
	for {
		tok, err := dec.Token()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return nil, err
		}
		switch t := tok.(type) {
		case xml.StartElement:
			stack = append(stack, t.Name.Local)
		case xml.EndElement:
			if len(stack) > 0 {
				stack = stack[:len(stack)-1]
			}
		case xml.CharData:
			val := strings.TrimSpace(string(t))
			if val == "" || len(stack) == 0 {
				continue
			}
			cur := stack[len(stack)-1]
			if cur == "Status" && len(stack) >= 2 && stack[len(stack)-2] == "Results" {
				status = val
			} else if cur == "Data" && len(stack) >= 2 {
				kv[stack[len(stack)-2]] = val
			}
		}
	}
	if status != "200" && status != "S00" {
		snippet := string(xmlData)
		if len(snippet) > 400 {
			snippet = snippet[:400]
		}
		return nil, fmt.Errorf("FUS status=%s: %s", status, snippet)
	}
	return kv, nil
}

type fwInfo struct {
	fwVer    string
	filename string
	url      string
	key      []byte
	encSize  int64
	decSize  int64
}

func (c *fusClient) initFirmware(ctx context.Context, model, region, version string) (*fwInfo, error) {
	if _, err := c.post(ctx, "NF_SmartDownloadGenerateNonce.do", ""); err != nil {
		return nil, err
	}
	c.mu.RLock()
	nonce := c.nonce
	c.mu.RUnlock()
	lc := logicCheck(version, nonce)
	informXML := fmt.Sprintf(`<FUSMsg>
<FUSHdr><ProtoVer>1.0</ProtoVer><SessionID>0</SessionID><MsgID>1</MsgID></FUSHdr>
<FUSBody><Put>
<CmdID>1</CmdID>
<ACCESS_MODE><Data>1</Data></ACCESS_MODE>
<BINARY_NATURE><Data>1</Data></BINARY_NATURE>
<REQUEST_TYPE><Data>2</Data></REQUEST_TYPE>
<LOGIC_CHECK><Data>%s</Data></LOGIC_CHECK>
<BINARY_SW_VERSION><Data>%s</Data></BINARY_SW_VERSION>
<BINARY_LOCAL_CODE><Data>%s</Data></BINARY_LOCAL_CODE>
<BINARY_MODEL_NAME><Data>%s</Data></BINARY_MODEL_NAME>
</Put><Get><CmdID>2</CmdID><BINARY_SW_VERSION></BINARY_SW_VERSION></Get></FUSBody></FUSMsg>`, lc, version, region, model)

	raw, err := c.post(ctx, "NF_SmartDownloadBinaryInform.do", informXML)
	if err != nil {
		return nil, err
	}
	kv, err := parseFUSKV(raw)
	if err != nil {
		return nil, err
	}
	fwVer := kv["BINARY_SW_VERSION"]
	if fwVer == "" {
		fwVer = kv["LATEST_FW_VERSION"]
	}
	filename := kv["BINARY_NAME"]
	path := kv["MODEL_PATH"]
	encSize, err := strconv.ParseInt(kv["BINARY_BYTE_SIZE"], 10, 64)
	if err != nil {
		return nil, fmt.Errorf("bad BINARY_BYTE_SIZE: %w", err)
	}
	modelType := kv["DEVICE_MODEL_TYPE"]
	reg := kv["BINARY_LOCAL_CODE"]
	if reg == "" {
		reg = kv["DEVICE_LOCAL_CODE"]
	}
	if reg == "" {
		reg = region
	}
	logicVal := kv["LOGIC_VALUE_FACTORY"]
	if logicVal == "" {
		logicVal = kv["LOGIC_VALUE_HOME"]
	}
	sum := md5.Sum([]byte(logicCheck(fwVer, logicVal)))
	key := sum[:]

	start := len(filename) - 25
	if start < 0 {
		start = 0
	}
	end := len(filename) - 9
	if end < 0 {
		end = 0
	}
	c.mu.RLock()
	nonce = c.nonce
	c.mu.RUnlock()
	initLC := logicCheck(filename[start:end], nonce)
	initXML := fmt.Sprintf(`<FUSMsg>
<FUSHdr><ProtoVer>1.0</ProtoVer><SessionID>0</SessionID><MsgID>1</MsgID></FUSHdr>
<FUSBody><Put>
<BINARY_NAME><Data>%s</Data></BINARY_NAME>
<BINARY_SW_VERSION><Data>%s</Data></BINARY_SW_VERSION>
<DEVICE_LOCAL_CODE><Data>%s</Data></DEVICE_LOCAL_CODE>
<DEVICE_MODEL_TYPE><Data>%s</Data></DEVICE_MODEL_TYPE>
<LOGIC_CHECK><Data>%s</Data></LOGIC_CHECK>
</Put></FUSBody></FUSMsg>`, filename, fwVer, reg, modelType, initLC)

	raw, err = c.post(ctx, "NF_SmartDownloadBinaryInitForMass.do", initXML)
	if err != nil {
		return nil, err
	}
	if _, err := parseFUSKV(raw); err != nil {
		return nil, err
	}

	url := fmt.Sprintf("%s/NF_SmartDownloadBinaryForMass.do?file=%s%s", dlHost, path, filename)
	lastCT, err := c.getRange(ctx, url, encSize-16, encSize-1)
	if err != nil {
		return nil, err
	}
	lastPT, err := decryptECB(key, lastCT)
	if err != nil {
		return nil, err
	}
	decSize := encSize
	pad := int(lastPT[15])
	if pad >= 1 && pad <= 16 {
		ok := true
		for i := 16 - pad; i < 16; i++ {
			if int(lastPT[i]) != pad {
				ok = false
				break
			}
		}
		if ok {
			decSize = encSize - int64(pad)
		}
	}
	return &fwInfo{
		fwVer:    fwVer,
		filename: filename,
		url:      url,
		key:      key,
		encSize:  encSize,
		decSize:  decSize,
	}, nil
}

func (c *fusClient) fetchDecBytes(ctx context.Context, fw *fwInfo, start, length int64) ([]byte, error) {
	end := start + length
	if end > fw.decSize {
		end = fw.decSize
	}
	if end <= start {
		return nil, nil
	}
	aStart := start &^ 15
	aEnd := (end - 1) | 15
	if aEnd >= fw.encSize {
		aEnd = fw.encSize - 1
	}
	ct, err := c.getRange(ctx, fw.url, aStart, aEnd)
	if err != nil {
		return nil, err
	}
	pt, err := decryptECB(fw.key, ct)
	if err != nil {
		return nil, err
	}
	skip := start - aStart
	return pt[skip : skip+(end-start)], nil
}

type zipEntry struct {
	name      string
	method    uint16
	crc32     uint32
	compSize  int64
	uncompSz  int64
	lho       int64
	dataStart int64
}

func (c *fusClient) listZip(ctx context.Context, fw *fwInfo) ([]zipEntry, error) {
	tailLen := int64(65664)
	if tailLen > fw.decSize {
		tailLen = fw.decSize
	}
	tail, err := c.fetchDecBytes(ctx, fw, fw.decSize-tailLen, tailLen)
	if err != nil {
		return nil, err
	}
	eocdPos := bytes.LastIndex(tail, []byte("PK\x05\x06"))
	if eocdPos < 0 {
		return nil, errors.New("ZIP EOCD not found")
	}
	cdSize := int64(binary.LittleEndian.Uint32(tail[eocdPos+12 : eocdPos+16]))
	cdOff := int64(binary.LittleEndian.Uint32(tail[eocdPos+16 : eocdPos+20]))
	if z64Loc := bytes.LastIndex(tail[:eocdPos], []byte("PK\x06\x07")); z64Loc >= 0 {
		z64Off := int64(binary.LittleEndian.Uint64(tail[z64Loc+8 : z64Loc+16]))
		z64, err := c.fetchDecBytes(ctx, fw, z64Off, 56)
		if err != nil {
			return nil, err
		}
		if !bytes.HasPrefix(z64, []byte("PK\x06\x06")) {
			return nil, errors.New("bad ZIP64 EOCD")
		}
		cdSize = int64(binary.LittleEndian.Uint64(z64[40:48]))
		cdOff = int64(binary.LittleEndian.Uint64(z64[48:56]))
	}
	cd, err := c.fetchDecBytes(ctx, fw, cdOff, cdSize)
	if err != nil {
		return nil, err
	}
	var out []zipEntry
	pos := 0
	for pos+46 <= len(cd) {
		if !bytes.Equal(cd[pos:pos+4], []byte("PK\x01\x02")) {
			break
		}
		method := binary.LittleEndian.Uint16(cd[pos+10 : pos+12])
		crc := binary.LittleEndian.Uint32(cd[pos+16 : pos+20])
		cSz := int64(binary.LittleEndian.Uint32(cd[pos+20 : pos+24]))
		uSz := int64(binary.LittleEndian.Uint32(cd[pos+24 : pos+28]))
		nLen := int(binary.LittleEndian.Uint16(cd[pos+28 : pos+30]))
		eLen := int(binary.LittleEndian.Uint16(cd[pos+30 : pos+32]))
		cLen := int(binary.LittleEndian.Uint16(cd[pos+32 : pos+34]))
		lho := int64(binary.LittleEndian.Uint32(cd[pos+42 : pos+46]))
		name := string(cd[pos+46 : pos+46+nLen])
		extra := cd[pos+46+nLen : pos+46+nLen+eLen]
		ep := 0
		for ep+4 <= len(extra) {
			eid := binary.LittleEndian.Uint16(extra[ep : ep+2])
			esz := int(binary.LittleEndian.Uint16(extra[ep+2 : ep+4]))
			eb := extra[ep+4 : ep+4+esz]
			if eid == 0x0001 {
				o := 0
				if uSz == 0xFFFFFFFF && o+8 <= len(eb) {
					uSz = int64(binary.LittleEndian.Uint64(eb[o : o+8]))
					o += 8
				}
				if cSz == 0xFFFFFFFF && o+8 <= len(eb) {
					cSz = int64(binary.LittleEndian.Uint64(eb[o : o+8]))
					o += 8
				}
				if lho == 0xFFFFFFFF && o+8 <= len(eb) {
					lho = int64(binary.LittleEndian.Uint64(eb[o : o+8]))
				}
			}
			ep += 4 + esz
		}
		lh, err := c.fetchDecBytes(ctx, fw, lho, 30)
		if err != nil {
			return nil, err
		}
		if !bytes.HasPrefix(lh, []byte("PK\x03\x04")) {
			return nil, fmt.Errorf("bad local header for %s", name)
		}
		lhN := int64(binary.LittleEndian.Uint16(lh[26:28]))
		lhE := int64(binary.LittleEndian.Uint16(lh[28:30]))
		out = append(out, zipEntry{
			name:      name,
			method:    method,
			crc32:     crc,
			compSize:  cSz,
			uncompSz:  uSz,
			lho:       lho,
			dataStart: lho + 30 + lhN + lhE,
		})
		pos += 46 + nLen + eLen + cLen
	}
	return out, nil
}

type chunkResult struct {
	idx  int64
	data []byte
	err  error
}

type parallelRangeReader struct {
	ctx       context.Context
	cancel    context.CancelFunc
	client    *fusClient
	fw        *fwInfo
	dataStart int64
	dataEnd   int64
	aStart    int64
	aEnd      int64
	chunkSize int64
	total     int64

	nextIdx  int64
	ready    map[int64][]byte
	cur      []byte
	resCh    chan chunkResult
	slots    chan struct{}
	wg       sync.WaitGroup
	err      error
	dlBytes  atomic.Int64
	reinitFn func(context.Context) error
	reinitMu sync.Mutex
}

func newParallelRangeReader(
	parent context.Context,
	client *fusClient,
	fw *fwInfo,
	dataStart, compSize int64,
	workers int,
	chunkSize int64,
	reinitFn func(context.Context) error,
) *parallelRangeReader {
	ctx, cancel := context.WithCancel(parent)
	dataEnd := dataStart + compSize
	aStart := dataStart &^ 15
	aEnd := (dataEnd - 1) | 15
	if aEnd >= fw.encSize {
		aEnd = fw.encSize - 1
	}
	totalBytes := aEnd - aStart + 1
	totalChunks := (totalBytes + chunkSize - 1) / chunkSize

	maxInFlight := workers + 4
	r := &parallelRangeReader{
		ctx:       ctx,
		cancel:    cancel,
		client:    client,
		fw:        fw,
		dataStart: dataStart,
		dataEnd:   dataEnd,
		aStart:    aStart,
		aEnd:      aEnd,
		chunkSize: chunkSize,
		total:     totalChunks,
		ready:     make(map[int64][]byte, maxInFlight),
		resCh:     make(chan chunkResult, maxInFlight),
		slots:     make(chan struct{}, maxInFlight),
		reinitFn:  reinitFn,
	}
	for i := 0; i < maxInFlight; i++ {
		r.slots <- struct{}{}
	}
	jobs := make(chan int64, maxInFlight)
	go func() {
		defer close(jobs)
		for idx := int64(0); idx < totalChunks; idx++ {
			select {
			case <-ctx.Done():
				return
			case <-r.slots:
			}
			select {
			case <-ctx.Done():
				return
			case jobs <- idx:
			}
		}
	}()
	for w := 0; w < workers; w++ {
		r.wg.Add(1)
		go r.worker(jobs)
	}
	return r
}

func (r *parallelRangeReader) worker(jobs <-chan int64) {
	defer r.wg.Done()
	for idx := range jobs {
		cStart := r.aStart + idx*r.chunkSize
		cEnd := cStart + r.chunkSize - 1
		if cEnd > r.aEnd {
			cEnd = r.aEnd
		}
		var ct []byte
		var err error
		for attempt := 0; attempt < 8; attempt++ {
			if r.ctx.Err() != nil {
				return
			}
			ct, err = r.client.getRange(r.ctx, r.fw.url, cStart, cEnd)
			if err == nil {
				break
			}
			if r.reinitFn != nil && (strings.Contains(err.Error(), "403") || strings.Contains(err.Error(), "401")) {
				r.reinitMu.Lock()
				_ = r.reinitFn(r.ctx)
				r.reinitMu.Unlock()
			}
			wait := time.Duration(attempt+1) * time.Second
			if wait > 8*time.Second {
				wait = 8 * time.Second
			}
			select {
			case <-r.ctx.Done():
				return
			case <-time.After(wait):
			}
		}
		if err != nil {
			select {
			case r.resCh <- chunkResult{idx: idx, err: err}:
			case <-r.ctx.Done():
			}
			return
		}
		pt, err := decryptECB(r.fw.key, ct)
		if err != nil {
			select {
			case r.resCh <- chunkResult{idx: idx, err: err}:
			case <-r.ctx.Done():
			}
			return
		}
		r.dlBytes.Add(int64(len(ct)))
		if idx == 0 {
			skip := r.dataStart - r.aStart
			pt = pt[skip:]
		}
		if cEnd == r.aEnd {
			tailTrim := (r.aEnd + 1) - r.dataEnd
			if tailTrim > 0 && int64(len(pt)) >= tailTrim {
				pt = pt[:int64(len(pt))-tailTrim]
			}
		}
		select {
		case r.resCh <- chunkResult{idx: idx, data: pt}:
		case <-r.ctx.Done():
			return
		}
	}
}

func (r *parallelRangeReader) Read(p []byte) (int, error) {
	if r.err != nil {
		return 0, r.err
	}
	for len(r.cur) == 0 {
		if r.nextIdx >= r.total {
			return 0, io.EOF
		}
		if b, ok := r.ready[r.nextIdx]; ok {
			delete(r.ready, r.nextIdx)
			r.cur = b
			r.nextIdx++
			r.slots <- struct{}{}
			continue
		}
		select {
		case <-r.ctx.Done():
			return 0, r.ctx.Err()
		case res := <-r.resCh:
			if res.err != nil {
				r.err = res.err
				r.cancel()
				return 0, res.err
			}
			r.ready[res.idx] = res.data
		}
	}
	n := copy(p, r.cur)
	r.cur = r.cur[n:]
	return n, nil
}

func (r *parallelRangeReader) Close() error {
	r.cancel()
	r.wg.Wait()
	return nil
}

func main() {
	model := flag.String("model", "SM-S938B", "Samsung model")
	region := flag.String("region", "EUX", "CSC region")
	version := flag.String("version", "", "PDA/CSC/CP/PDA version triple")
	listOnly := flag.Bool("list", false, "List ZIP entries and exit")
	zipMember := flag.String("zip-member", "", "Extract ZIP member by prefix (e.g. BL_ or AP_)")
	tarMember := flag.String("tar-member", "", "Extract single TAR member inside the chosen ZIP member (e.g. super.img.lz4)")
	outPath := flag.String("out", "", "Output file path")
	workers := flag.Int("workers", 16, "Parallel HTTP range workers")
	chunkMB := flag.Int("chunk-mb", 8, "Chunk size in MiB")
	flag.Parse()

	if *version == "" {
		fmt.Fprintln(os.Stderr, "error: -version is required")
		os.Exit(2)
	}

	ctx := context.Background()
	client := newFusClient(*workers)
	fw, err := client.initFirmware(ctx, *model, *region, *version)
	if err != nil {
		fmt.Fprintf(os.Stderr, "init failed: %v\n", err)
		os.Exit(1)
	}
	fmt.Printf("FW: %s -> %s (%.2f GiB)\n", fw.fwVer, fw.filename, float64(fw.decSize)/(1024*1024*1024))

	entries, err := client.listZip(ctx, fw)
	if err != nil {
		fmt.Fprintf(os.Stderr, "listZip failed: %v\n", err)
		os.Exit(1)
	}
	if *listOnly {
		for _, e := range entries {
			fmt.Printf("  %-88s method=%d comp=%.3fGiB uncomp=%.3fGiB off=%d\n",
				e.name, e.method, float64(e.compSize)/(1024*1024*1024), float64(e.uncompSz)/(1024*1024*1024), e.dataStart)
		}
		return
	}

	if *zipMember == "" {
		fmt.Fprintln(os.Stderr, "error: specify -list or -zip-member")
		os.Exit(2)
	}
	var chosen *zipEntry
	for i := range entries {
		if strings.HasPrefix(entries[i].name, *zipMember) {
			chosen = &entries[i]
			break
		}
	}
	if chosen == nil {
		fmt.Fprintf(os.Stderr, "no ZIP entry matching prefix %q\n", *zipMember)
		os.Exit(1)
	}
	if *outPath == "" {
		if *tarMember != "" {
			*outPath = filepath.Base(*tarMember)
		} else {
			*outPath = chosen.name
		}
	}
	if err := os.MkdirAll(filepath.Dir(*outPath), 0o755); err != nil {
		fmt.Fprintf(os.Stderr, "mkdir: %v\n", err)
		os.Exit(1)
	}

	reinit := func(rctx context.Context) error {
		_, err := client.initFirmware(rctx, *model, *region, *version)
		return err
	}
	pr := newParallelRangeReader(ctx, client, fw, chosen.dataStart, chosen.compSize, *workers, int64(*chunkMB)*1024*1024, reinit)
	defer pr.Close()

	var stream io.Reader = pr
	var fl io.ReadCloser
	if chosen.method == 8 {
		fl = flate.NewReader(pr)
		defer fl.Close()
		stream = fl
	} else if chosen.method != 0 {
		fmt.Fprintf(os.Stderr, "unsupported zip compression method %d\n", chosen.method)
		os.Exit(1)
	}

	t0 := time.Now()
	stopProg := make(chan struct{})
	var written atomic.Int64
	go func() {
		tick := time.NewTicker(5 * time.Second)
		defer tick.Stop()
		for {
			select {
			case <-stopProg:
				return
			case <-tick.C:
				el := time.Since(t0).Seconds()
				dl := pr.dlBytes.Load()
				wr := written.Load()
				fmt.Printf("[%.0fs] dl=%.2f/%.2f GiB (%.1f MiB/s) out=%.2f GiB\n",
					el, float64(dl)/(1024*1024*1024), float64(chosen.compSize)/(1024*1024*1024),
					float64(dl)/(1024*1024)/el, float64(wr)/(1024*1024*1024))
			}
		}
	}()
	defer close(stopProg)

	if *tarMember != "" {
		tr := tar.NewReader(stream)
		found := false
		for {
			hdr, err := tr.Next()
			if errors.Is(err, io.EOF) {
				break
			}
			if err != nil {
				fmt.Fprintf(os.Stderr, "tar read error: %v\n", err)
				os.Exit(1)
			}
			fmt.Printf("tar entry: %-40s size=%.2f MiB\n", hdr.Name, float64(hdr.Size)/(1024*1024))
			if hdr.Name == *tarMember || filepath.Base(hdr.Name) == *tarMember {
				out, err := os.Create(*outPath)
				if err != nil {
					fmt.Fprintf(os.Stderr, "create %s: %v\n", *outPath, err)
					os.Exit(1)
				}
				buf := make([]byte, 1024*1024)
				for {
					n, rerr := tr.Read(buf)
					if n > 0 {
						if _, werr := out.Write(buf[:n]); werr != nil {
							out.Close()
							fmt.Fprintf(os.Stderr, "write: %v\n", werr)
							os.Exit(1)
						}
						written.Add(int64(n))
					}
					if errors.Is(rerr, io.EOF) {
						break
					}
					if rerr != nil {
						out.Close()
						fmt.Fprintf(os.Stderr, "read tar member: %v\n", rerr)
						os.Exit(1)
					}
				}
				if err := out.Close(); err != nil {
					fmt.Fprintf(os.Stderr, "close: %v\n", err)
					os.Exit(1)
				}
				found = true
				break
			}
		}
		if !found {
			fmt.Fprintf(os.Stderr, "tar member %q not found in %s\n", *tarMember, chosen.name)
			os.Exit(1)
		}
		el := time.Since(t0).Seconds()
		fmt.Printf("OK: %s (%.2f GiB in %.1fs, avg %.1f MiB/s)\n",
			*outPath, float64(written.Load())/(1024*1024*1024), el, float64(pr.dlBytes.Load())/(1024*1024)/el)
		return
	}

	out, err := os.Create(*outPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "create %s: %v\n", *outPath, err)
		os.Exit(1)
	}
	h := crc32.NewIEEE()
	mw := io.MultiWriter(out, h)
	buf := make([]byte, 1024*1024)
	for {
		n, rerr := stream.Read(buf)
		if n > 0 {
			if _, werr := mw.Write(buf[:n]); werr != nil {
				out.Close()
				fmt.Fprintf(os.Stderr, "write: %v\n", werr)
				os.Exit(1)
			}
			written.Add(int64(n))
		}
		if errors.Is(rerr, io.EOF) {
			break
		}
		if rerr != nil {
			out.Close()
			fmt.Fprintf(os.Stderr, "read: %v\n", rerr)
			os.Exit(1)
		}
	}
	if err := out.Close(); err != nil {
		fmt.Fprintf(os.Stderr, "close: %v\n", err)
		os.Exit(1)
	}
	gotCRC := h.Sum32()
	if gotCRC != chosen.crc32 || written.Load() != chosen.uncompSz {
		fmt.Fprintf(os.Stderr, "integrity mismatch: crc %08x!=%08x len %d!=%d\n", gotCRC, chosen.crc32, written.Load(), chosen.uncompSz)
		os.Exit(1)
	}
	el := time.Since(t0).Seconds()
	fmt.Printf("OK: %s (%d B, crc32=%08x, %.1fs, avg %.1f MiB/s)\n",
		*outPath, written.Load(), gotCRC, el, float64(pr.dlBytes.Load())/(1024*1024)/el)
}
