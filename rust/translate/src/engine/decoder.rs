const SPACE: char = '\u{2581}';

enum TargetPiece {
    Skip,
    Text(String),
    Byte(u8),
}

pub(super) struct TargetDecoder {
    pieces: Vec<TargetPiece>,
}

impl TargetDecoder {
    pub(super) fn from_spm_bytes(data: &[u8]) -> Result<Self, String> {
        let mut pieces = Vec::new();
        let mut reader = Pb::new(data);
        while let Some((field, wire)) = reader.tag()? {
            match (field, wire) {
                (1, 2) => {
                    let message = reader.bytes()?;
                    pieces.push(parse_piece(message)?);
                }
                _ => reader.skip(wire)?,
            }
        }
        Ok(Self { pieces })
    }

    pub(super) fn len(&self) -> usize {
        self.pieces.len()
    }

    pub(super) fn decode(&self, ids: &[u32]) -> String {
        let mut out = String::new();
        let mut pending_bytes = Vec::new();
        let flush_bytes = |out: &mut String, pending: &mut Vec<u8>| {
            if !pending.is_empty() {
                out.push_str(&String::from_utf8_lossy(pending));
                pending.clear();
            }
        };
        for &id in ids {
            match self.pieces.get(id as usize) {
                Some(TargetPiece::Byte(byte)) => pending_bytes.push(*byte),
                Some(TargetPiece::Text(text)) => {
                    flush_bytes(&mut out, &mut pending_bytes);
                    out.push_str(text);
                }
                Some(TargetPiece::Skip) | None => {
                    flush_bytes(&mut out, &mut pending_bytes);
                }
            }
        }
        flush_bytes(&mut out, &mut pending_bytes);
        out.trim_start().to_owned()
    }
}

fn parse_piece(message: &[u8]) -> Result<TargetPiece, String> {
    let mut piece = String::new();
    let mut piece_type = 1u64;
    let mut reader = Pb::new(message);
    while let Some((field, wire)) = reader.tag()? {
        match (field, wire) {
            (1, 2) => piece = String::from_utf8_lossy(reader.bytes()?).into_owned(),
            (3, 0) => piece_type = reader.varint()?,
            _ => reader.skip(wire)?,
        }
    }
    Ok(match piece_type {
        2 | 3 => TargetPiece::Skip,
        6 => parse_byte_piece(&piece).map_or_else(
            || TargetPiece::Text(piece.replace(SPACE, " ")),
            TargetPiece::Byte,
        ),
        _ => TargetPiece::Text(piece.replace(SPACE, " ")),
    })
}

fn parse_byte_piece(piece: &str) -> Option<u8> {
    let hex = piece.strip_prefix("<0x")?.strip_suffix('>')?;
    (hex.len() == 2 && hex.bytes().all(|byte| byte.is_ascii_hexdigit()))
        .then(|| u8::from_str_radix(hex, 16).ok())
        .flatten()
}

struct Pb<'a> {
    bytes: &'a [u8],
    pos: usize,
}

impl<'a> Pb<'a> {
    fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, pos: 0 }
    }

    fn tag(&mut self) -> Result<Option<(u64, u64)>, String> {
        if self.pos >= self.bytes.len() {
            return Ok(None);
        }
        let key = self.varint()?;
        Ok(Some((key >> 3, key & 7)))
    }

    fn varint(&mut self) -> Result<u64, String> {
        let mut result = 0u64;
        let mut shift = 0u32;
        while self.pos < self.bytes.len() {
            let byte = self.bytes[self.pos];
            self.pos += 1;
            if shift < 64 {
                result |= u64::from(byte & 0x7f) << shift;
            }
            if byte & 0x80 == 0 {
                return Ok(result);
            }
            shift = shift.saturating_add(7);
            if shift >= 70 {
                return Err("malformed tokenizer protobuf: overlong varint".to_owned());
            }
        }
        Err("malformed tokenizer protobuf: truncated varint".to_owned())
    }

    fn bytes(&mut self) -> Result<&'a [u8], String> {
        let len = usize::try_from(self.varint()?)
            .map_err(|_| "malformed tokenizer protobuf: field length overflow".to_owned())?;
        let end = self
            .pos
            .checked_add(len)
            .filter(|&end| end <= self.bytes.len())
            .ok_or_else(|| "malformed tokenizer protobuf: truncated field".to_owned())?;
        let slice = &self.bytes[self.pos..end];
        self.pos = end;
        Ok(slice)
    }

    fn skip(&mut self, wire: u64) -> Result<(), String> {
        match wire {
            0 => self.varint().map(|_| ()),
            1 => self.advance(8),
            2 => self.bytes().map(|_| ()),
            5 => self.advance(4),
            _ => Err(format!(
                "malformed tokenizer protobuf: unsupported wire type {wire}"
            )),
        }
    }

    fn advance(&mut self, count: usize) -> Result<(), String> {
        let end = self
            .pos
            .checked_add(count)
            .filter(|&end| end <= self.bytes.len())
            .ok_or_else(|| "malformed tokenizer protobuf: truncated fixed field".to_owned())?;
        self.pos = end;
        Ok(())
    }
}
