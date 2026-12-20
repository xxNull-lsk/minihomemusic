package library

import (
	"bytes"
	"encoding/binary"
	"errors"
	"io"
	"os"
	"strings"
)

// durationForFile estimates the playback duration in seconds without external
// binaries. It understands the container formats MiniHomeMusic can serve.
func durationForFile(f *os.File, ext string) float64 {
	ext = strings.ToLower(ext)
	switch ext {
	case ".mp3":
		return mp3Duration(f)
	case ".flac":
		return flacDuration(f)
	case ".wav":
		return wavDuration(f)
	case ".m4a", ".mp4", ".m4b":
		return mp4Duration(f)
	case ".ogg", ".oga", ".opus":
		return oggDuration(f)
	case ".aac":
		return adtsDuration(f)
	default:
		return 0
	}
}

func readAt(f *os.File, off int64, buf []byte) (int, error) {
	n, err := f.ReadAt(buf, off)
	if errors.Is(err, io.EOF) {
		err = nil
	}
	return n, err
}

func mp3Duration(f *os.File) float64 {
	st, err := f.Stat()
	if err != nil {
		return 0
	}
	size := st.Size()
	if size < 4 {
		return 0
	}
	start := int64(0)
	var header [10]byte
	if n, _ := readAt(f, 0, header[:]); n == 10 && string(header[:3]) == "ID3" {
		tagSize := int64(header[6]&0x7f)<<21 | int64(header[7]&0x7f)<<14 | int64(header[8]&0x7f)<<7 | int64(header[9]&0x7f)
		start = 10 + tagSize
		if header[5]&0x10 != 0 {
			start += 10
		}
	}
	end := size
	var tail [128]byte
	if n, _ := readAt(f, size-128, tail[:]); n == 128 && bytes.Equal(tail[:3], []byte("TAG")) {
		end -= 128
	}
	if start >= end || start < 0 {
		return 0
	}

	window := int64(128 * 1024)
	if avail := end - start; window > avail {
		window = avail
	}
	buf := make([]byte, int(window))
	n, _ := readAt(f, start, buf)
	buf = buf[:n]

	for i := 0; i+4 <= len(buf); i++ {
		if buf[i] != 0xff || buf[i+1]&0xe0 != 0xe0 {
			continue
		}
		versionBits := (buf[i+1] >> 3) & 0x03
		layerBits := (buf[i+1] >> 1) & 0x03
		if versionBits == 1 || layerBits == 0 {
			continue
		}
		bitrateIdx := int(buf[i+2] >> 4)
		srIdx := int((buf[i+2] >> 2) & 0x03)
		if bitrateIdx == 0 || bitrateIdx == 15 || srIdx == 3 {
			continue
		}
		var bitrate int
		switch {
		case versionBits == 3 && layerBits == 1:
			bitrate = []int{0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320}[bitrateIdx]
		case versionBits == 3 && layerBits == 2:
			bitrate = []int{0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384}[bitrateIdx]
		case versionBits == 3 && layerBits == 3:
			bitrate = []int{0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448}[bitrateIdx]
		case versionBits != 3 && layerBits == 1:
			bitrate = []int{0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160}[bitrateIdx]
		case versionBits != 3 && layerBits == 2:
			bitrate = []int{0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160}[bitrateIdx]
		default:
			bitrate = []int{0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256}[bitrateIdx]
		}
		var sampleRates []int
		switch versionBits {
		case 3:
			sampleRates = []int{44100, 48000, 32000}
		case 2:
			sampleRates = []int{22050, 24000, 16000}
		default:
			sampleRates = []int{11025, 12000, 8000}
		}
		sampleRate := sampleRates[srIdx]
		samplesPerFrame := 1152
		if layerBits == 1 && versionBits != 3 {
			samplesPerFrame = 576
		} else if layerBits == 3 {
			samplesPerFrame = 384
		}
		channelMode := int(buf[i+3] >> 6)

		// Xing/Info VBR header gives an exact frame count.
		sideInfo := 32
		if versionBits == 3 {
			if channelMode == 3 {
				sideInfo = 17
			}
		} else if channelMode == 3 {
			sideInfo = 9
		} else {
			sideInfo = 17
		}
		xingOff := i + 4 + sideInfo
		if xingOff+12 <= len(buf) {
			tagName := string(buf[xingOff : xingOff+4])
			if tagName == "Xing" || tagName == "Info" {
				flags := binary.BigEndian.Uint32(buf[xingOff+4 : xingOff+8])
				if flags&1 != 0 {
					frames := binary.BigEndian.Uint32(buf[xingOff+8 : xingOff+12])
					if frames > 0 {
						return float64(frames) * float64(samplesPerFrame) / float64(sampleRate)
					}
				}
			}
		}
		if bitrate <= 0 || sampleRate <= 0 {
			continue
		}
		audioBytes := end - (start + int64(i))
		if audioBytes <= 0 {
			return 0
		}
		return float64(audioBytes) * 8 / float64(bitrate*1000)
	}
	return 0
}

func flacDuration(f *os.File) float64 {
	var marker [4]byte
	if n, _ := readAt(f, 0, marker[:]); n != 4 || string(marker[:]) != "fLaC" {
		return 0
	}
	pos := int64(4)
	for i := 0; i < 64; i++ {
		var head [4]byte
		if n, _ := readAt(f, pos, head[:]); n != 4 {
			return 0
		}
		last := head[0]&0x80 != 0
		blockType := head[0] & 0x7f
		length := int64(head[1])<<16 | int64(head[2])<<8 | int64(head[3])
		pos += 4
		if blockType == 0 && length >= 34 {
			var p [34]byte
			if n, _ := readAt(f, pos, p[:]); n != 34 {
				return 0
			}
			sampleRate := int(p[10])<<12 | int(p[11])<<4 | int(p[12])>>4
			totalSamples := int64(p[13]&0x0f)<<32 | int64(p[14])<<24 | int64(p[15])<<16 | int64(p[16])<<8 | int64(p[17])
			if sampleRate > 0 && totalSamples > 0 {
				return float64(totalSamples) / float64(sampleRate)
			}
			return 0
		}
		pos += length
		if last {
			break
		}
	}
	return 0
}

func wavDuration(f *os.File) float64 {
	var head [12]byte
	if n, _ := readAt(f, 0, head[:]); n != 12 || string(head[:4]) != "RIFF" || string(head[8:12]) != "WAVE" {
		return 0
	}
	st, err := f.Stat()
	if err != nil {
		return 0
	}
	fileSize := st.Size()
	pos := int64(12)
	var byteRate uint32
	var dataSize int64 = -1
	for pos+8 <= fileSize {
		var chunk [8]byte
		if n, _ := readAt(f, pos, chunk[:]); n != 8 {
			break
		}
		id := string(chunk[:4])
		size := int64(binary.LittleEndian.Uint32(chunk[4:8]))
		body := pos + 8
		switch id {
		case "fmt ":
			buf := make([]byte, 16)
			if size < 16 || body+16 > fileSize {
				return 0
			}
			if n, _ := readAt(f, body, buf); n == 16 {
				byteRate = binary.LittleEndian.Uint32(buf[8:12])
				if byteRate == 0 {
					channels := binary.LittleEndian.Uint16(buf[2:4])
					sampleRate := binary.LittleEndian.Uint32(buf[4:8])
					blockAlign := binary.LittleEndian.Uint16(buf[12:14])
					if channels > 0 && sampleRate > 0 && blockAlign > 0 {
						byteRate = sampleRate * uint32(blockAlign)
					}
				}
			}
		case "data":
			dataSize = size
			if size == 0 || size == 0xffffffff || body+size > fileSize {
				dataSize = fileSize - body
			}
		}
		if byteRate > 0 && dataSize >= 0 {
			return float64(dataSize) / float64(byteRate)
		}
		if size < 0 {
			break
		}
		pos = body + size
		if size%2 == 1 {
			pos++
		}
	}
	return 0
}

func mp4Duration(f *os.File) float64 {
	st, err := f.Stat()
	if err != nil {
		return 0
	}
	size := st.Size()
	pos := int64(0)
	for pos+8 <= size {
		var head [16]byte
		if n, _ := readAt(f, pos, head[:8]); n != 8 {
			return 0
		}
		atomSize := int64(binary.BigEndian.Uint32(head[:4]))
		typ := string(head[4:8])
		headerLen := int64(8)
		if atomSize == 1 {
			if n, _ := readAt(f, pos+8, head[8:16]); n != 8 {
				return 0
			}
			atomSize = int64(binary.BigEndian.Uint64(head[8:16]))
			headerLen = 16
		} else if atomSize == 0 {
			atomSize = size - pos
		}
		if atomSize < headerLen {
			return 0
		}
		if typ == "moov" {
			bodyLen := atomSize - headerLen
			if bodyLen > 64<<20 {
				return 0
			}
			body := make([]byte, bodyLen)
			if n, _ := readAt(f, pos+headerLen, body); int64(n) != bodyLen {
				return 0
			}
			return findMvhdDuration(body)
		}
		pos += atomSize
	}
	return 0
}

func findMvhdDuration(data []byte) float64 {
	pos := 0
	for pos+8 <= len(data) {
		size := int64(binary.BigEndian.Uint32(data[pos : pos+4]))
		typ := string(data[pos+4 : pos+8])
		headerLen := 8
		if size == 1 {
			if pos+16 > len(data) {
				break
			}
			size = int64(binary.BigEndian.Uint64(data[pos+8 : pos+16]))
			headerLen = 16
		} else if size == 0 {
			size = int64(len(data) - pos)
		}
		if size < int64(headerLen) {
			break
		}
		end := pos + int(size)
		if end > len(data) || end < pos {
			break
		}
		if typ == "mvhd" {
			body := data[pos+headerLen : end]
			if len(body) >= 4 {
				version := body[0]
				if version == 1 && len(body) >= 32 {
					timescale := binary.BigEndian.Uint32(body[20:24])
					duration := binary.BigEndian.Uint64(body[24:32])
					if timescale > 0 {
						return float64(duration) / float64(timescale)
					}
				} else if len(body) >= 20 {
					timescale := binary.BigEndian.Uint32(body[12:16])
					duration := binary.BigEndian.Uint32(body[16:20])
					if timescale > 0 {
						return float64(duration) / float64(timescale)
					}
				}
			}
			return 0
		}
		pos = end
	}
	return 0
}

func oggDuration(f *os.File) float64 {
	st, err := f.Stat()
	if err != nil || st.Size() < 64 {
		return 0
	}
	headLen := int64(64 * 1024)
	if headLen > st.Size() {
		headLen = st.Size()
	}
	head := make([]byte, headLen)
	n, _ := readAt(f, 0, head)
	head = head[:n]
	idx := bytes.Index(head, []byte("OggS"))
	if idx < 0 || idx+27 >= len(head) {
		return 0
	}
	segments := int(head[idx+26])
	payloadOff := idx + 27 + segments
	if payloadOff >= len(head) {
		return 0
	}
	payload := head[payloadOff:]
	var sampleRate float64
	switch {
	case bytes.HasPrefix(payload, []byte("\x01vorbis")) && len(payload) >= 16:
		sampleRate = float64(binary.LittleEndian.Uint32(payload[12:16]))
	case bytes.HasPrefix(payload, []byte("OpusHead")):
		// Opus granule positions are always in 48 kHz units.
		sampleRate = 48000
	default:
		return 0
	}
	if sampleRate <= 0 {
		return 0
	}

	tailLen := int64(64 * 1024)
	if tailLen > st.Size() {
		tailLen = st.Size()
	}
	tail := make([]byte, tailLen)
	tn, _ := readAt(f, st.Size()-tailLen, tail)
	tail = tail[:tn]
	for off := len(tail) - 14; off >= 0; off-- {
		if tail[off] == 'O' && tail[off+1] == 'g' && tail[off+2] == 'g' && tail[off+3] == 'S' &&
			tail[off+4] == 0 && tail[off+5]&0x06 == 0 {
			granule := binary.LittleEndian.Uint64(tail[off+6 : off+14])
			if granule > 0 && granule != ^uint64(0) {
				return float64(granule) / sampleRate
			}
		}
	}
	return 0
}

func adtsDuration(f *os.File) float64 {
	st, err := f.Stat()
	if err != nil {
		return 0
	}
	size := st.Size()
	pos := int64(0)
	var hdr [10]byte
	if n, _ := readAt(f, 0, hdr[:]); n == 10 && string(hdr[:3]) == "ID3" {
		tagSize := int64(hdr[6]&0x7f)<<21 | int64(hdr[7]&0x7f)<<14 | int64(hdr[8]&0x7f)<<7 | int64(hdr[9]&0x7f)
		pos = 10 + tagSize
	}
	sampleRates := []int{96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350}
	var total float64
	frames := 0
	for pos+7 <= size && frames < 2_000_000 {
		if n, _ := readAt(f, pos, hdr[:7]); n != 7 {
			break
		}
		if hdr[0] != 0xff || hdr[1]&0xf6 != 0xf0 {
			pos++
			continue
		}
		srIdx := int((hdr[2] >> 2) & 0x0f)
		frameLen := int(hdr[3]&0x03)<<11 | int(hdr[4])<<3 | int(hdr[5])>>5
		if srIdx >= len(sampleRates) || frameLen < 7 {
			pos++
			continue
		}
		total += 1024.0 / float64(sampleRates[srIdx])
		frames++
		pos += int64(frameLen)
	}
	return total
}
