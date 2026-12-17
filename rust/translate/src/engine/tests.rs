use std::fs;

use sha2::{Digest, Sha256};

use super::*;
use crate::{
    Language, LanguagePair, LoadMode, ModelArtifact, SourceLanguage, TranslationCore,
    TranslationRequest,
};

fn tokenizer(pieces: &[(&str, u8)]) -> Vec<u8> {
    let mut bytes = Vec::new();
    for &(piece, kind) in pieces {
        let mut message = vec![0x0a, u8::try_from(piece.len()).unwrap()];
        message.extend_from_slice(piece.as_bytes());
        message.push(0x15);
        message.extend_from_slice(&0.0f32.to_le_bytes());
        message.extend_from_slice(&[0x18, kind]);
        bytes.extend_from_slice(&[0x0a, u8::try_from(message.len()).unwrap()]);
        bytes.extend_from_slice(&message);
    }
    bytes
}

fn valid_tokenizer() -> Vec<u8> {
    tokenizer(&[("</s>", 3), ("<unk>", 2), ("▁a", 1)])
}

// One intgemm8 embedding tensor, deliberately missing output quantization metadata.
fn incomplete_model(dim: i32) -> Vec<u8> {
    let mut data = vec![0; 3 * dim as usize];
    data.extend_from_slice(&1.0f32.to_le_bytes());
    let mut bytes = Vec::new();
    for value in [1u64, 1, 4, 0x4101, 2, data.len() as u64] {
        bytes.extend_from_slice(&value.to_le_bytes());
    }
    bytes.extend_from_slice(b"Wemb");
    bytes.extend_from_slice(&3i32.to_le_bytes());
    bytes.extend_from_slice(&dim.to_le_bytes());
    bytes.extend_from_slice(&0u64.to_le_bytes());
    bytes.extend_from_slice(&data);
    bytes
}

fn assert_load_failure(model: &[u8], source: &[u8], target: &[u8], expected: &str) {
    let directory = tempfile::tempdir().unwrap();
    let artifact = |name: &str, bytes: &[u8]| {
        let path = directory.path().join(name);
        fs::write(&path, bytes).unwrap();
        ModelArtifact {
            path,
            sha256: Sha256Digest::from_bytes(Sha256::digest(bytes).into()),
        }
    };
    let mut descriptor = ModelDescriptor {
        id: "synthetic".to_owned(),
        pair: LanguagePair {
            source: Language::RUSSIAN,
            target: Language::ENGLISH,
        },
        model: artifact("model.bin", model),
        source_tokenizer: artifact("source.spm", source),
        target_tokenizer: artifact("target.spm", target),
        load_mode: LoadMode::Lazy,
    };
    let mut request = TranslationRequest::new("a", Language::ENGLISH);
    request.source = SourceLanguage::Explicit(Language::RUSSIAN);
    for mode in [LoadMode::Lazy, LoadMode::Eager] {
        descriptor.load_mode = mode;
        let mut core = TranslationCore::default();
        if mode == LoadMode::Lazy {
            core.register_model(descriptor.clone()).unwrap();
        }
        for _ in 0..2 {
            let failure = if mode == LoadMode::Eager {
                core.register_model(descriptor.clone())
            } else {
                core.translate(&request).map(|_| ())
            };
            match failure {
                Err(TranslationError::ModelLoad { model_id, detail }) => {
                    assert_eq!(model_id, "synthetic");
                    assert!(
                        detail.contains(expected),
                        "expected {expected:?}, got {detail:?}"
                    );
                }
                other => panic!("expected model load rejection, got {other:?}"),
            }
        }
        assert_eq!(core.unregister_model("synthetic"), mode == LoadMode::Lazy);
    }
}

#[test]
fn tokenizer_guards_accept_a_usable_vocabulary() {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().join("valid.spm");
    fs::write(&path, valid_tokenizer()).unwrap();
    let vocab = load_vocab(&path).unwrap();
    let ids = vocab.encode_with_eos("a");
    assert_eq!(ids, vec![2, 0]);
    assert_eq!(vocab.decode(&ids), "a");
}

#[test]
fn matching_hashes_do_not_allow_empty_or_unusable_source_and_target_vocabularies() {
    let valid = valid_tokenizer();
    let cases = [
        (Vec::new(), "tokenizer vocabulary is empty"),
        (
            b"not a sentencepiece tokenizer".to_vec(),
            "tokenizer vocabulary is empty",
        ),
        (tokenizer(&[("<unk>", 2), ("▁a", 1)]), "must contain EOS"),
        (tokenizer(&[("</s>", 3), ("▁a", 1)]), "must contain EOS"),
    ];
    for (malformed, expected) in cases {
        assert_load_failure(b"unused weights", &malformed, &valid, expected);
        assert_load_failure(b"unused weights", &valid, &malformed, expected);
    }
}

#[test]
fn matching_hashes_do_not_allow_overflowing_tokenizer_lengths_to_escape() {
    let mut malformed = vec![0x0a];
    malformed.extend_from_slice(&[0xff; 9]);
    malformed.push(0x01);
    let valid = valid_tokenizer();
    assert_load_failure(
        b"unused weights",
        &malformed,
        &valid,
        "backend panicked during model loading",
    );
    assert_load_failure(
        b"unused weights",
        &valid,
        &malformed,
        "backend panicked during model loading",
    );
}

#[test]
fn matching_hashes_do_not_allow_zero_embedding_dimensions_to_escape() {
    let valid = valid_tokenizer();
    assert_load_failure(&incomplete_model(0), &valid, &valid, "divide by zero");
}

#[test]
fn matching_hashes_do_not_allow_missing_output_quantization_to_escape() {
    let valid = valid_tokenizer();
    assert_load_failure(
        &incomplete_model(4),
        &valid,
        &valid,
        "model has no output-projection QuantMultA",
    );
}

#[test]
fn non_string_backend_panics_are_reported() {
    let result: Result<(), String> = backend_call("inference", || std::panic::panic_any(42u32));
    assert_eq!(
        result,
        Err("backend panicked during inference: non-string panic payload".to_owned())
    );
}

fn byte_fallback_tokenizer(extra: &[(&str, u8)]) -> Vec<u8> {
    let mut pieces: Vec<(String, u8)> = vec![("</s>".to_owned(), 3), ("<unk>".to_owned(), 2)];
    for byte in 0u8..=255 {
        pieces.push((format!("<0x{byte:02X}>"), 6));
    }
    for &(piece, kind) in extra {
        pieces.push((piece.to_owned(), kind));
    }
    let refs: Vec<(&str, u8)> = pieces.iter().map(|(p, k)| (p.as_str(), *k)).collect();
    tokenizer(&refs)
}

#[test]
fn target_decoder_matches_normal_pieces_and_skips_control_and_unknown() {
    let bytes = tokenizer(&[
        ("</s>", 3),
        ("<unk>", 2),
        ("▁Hello", 1),
        ("▁world", 1),
        ("!", 4),
    ]);
    let vocab = SpmVocab::from_bytes(&bytes);
    let decoder = TargetDecoder::from_spm_bytes(&bytes).unwrap();
    assert_eq!(decoder.len(), vocab.len());

    let ids = [0, 2, 1, 3, 4, 0, 999];
    assert_eq!(decoder.decode(&ids), "Hello world!");
    assert_eq!(decoder.decode(&ids), vocab.decode(&ids));
}

#[test]
fn target_decoder_decodes_multibyte_emoji_and_ascii_byte_fallback_pieces() {
    let bytes = byte_fallback_tokenizer(&[
        ("▁", 1),
        ("TEO", 1),
        ("les0", 1),
        ("▁[en]-", 1),
        ("[ru]:", 1),
        ("▁Very", 1),
        ("▁nice", 1),
        ("▁today", 1),
        ("jackaa", 1),
        ("https://t.me/", 1),
        ("MadC", 1),
        ("faU", 1),
    ]);
    let decoder = TargetDecoder::from_spm_bytes(&bytes).unwrap();
    let byte_id = |b: u8| 2u32 + u32::from(b);
    let base = 258u32;

    // 😇 (F0 9F 98 87) immediately before normal piece "TEO"
    let emoji_ids = [
        base,
        byte_id(0xF0),
        byte_id(0x9F),
        byte_id(0x98),
        byte_id(0x87),
        base + 1,
    ];
    assert_eq!(decoder.decode(&emoji_ids), "😇TEO");

    // @jackaa__ [en]->[ru]: Very nice today
    let mention_ids = [
        base,
        byte_id(b'@'),
        base + 8,
        byte_id(b'_'),
        byte_id(b'_'),
        base + 3,
        byte_id(b'>'),
        base + 4,
        base + 5,
        base + 6,
        base + 7,
    ];
    assert_eq!(
        decoder.decode(&mention_ids),
        "@jackaa__ [en]->[ru]: Very nice today"
    );

    // https://t.me/+MadCQfaU with byte-fallback '+' (0x2B) and 'Q' (0x51)
    let url_ids = [
        base,
        base + 9,
        byte_id(b'+'),
        base + 10,
        byte_id(b'Q'),
        base + 11,
    ];
    assert_eq!(decoder.decode(&url_ids), "https://t.me/+MadCQfaU");
}

#[test]
fn target_decoder_preserves_literal_hex_text_and_byte_encoded_space_marker() {
    let bytes = byte_fallback_tokenizer(&[("▁<0x40>", 1), ("▁<0xF0>", 4), ("▁literal", 1)]);
    let decoder = TargetDecoder::from_spm_bytes(&bytes).unwrap();
    let byte_id = |b: u8| 2u32 + u32::from(b);
    let base = 258u32;

    // Normal/user-defined pieces literally spelled "<0x40>" or "<0xF0>" are never rewritten.
    assert_eq!(decoder.decode(&[base, base + 1]), "<0x40> <0xF0>");

    // Byte-encoded U+2581 ('▁' = E2 96 81) stays literal '▁' instead of turning into a space.
    assert_eq!(
        decoder.decode(&[byte_id(0xE2), byte_id(0x96), byte_id(0x81), base + 2]),
        "\u{2581} literal"
    );
}

#[test]
fn target_decoder_uses_utf8_lossy_replacement_for_invalid_byte_sequences() {
    let bytes = byte_fallback_tokenizer(&[("▁hi", 1), ("▁bye", 1)]);
    let decoder = TargetDecoder::from_spm_bytes(&bytes).unwrap();
    let byte_id = |b: u8| 2u32 + u32::from(b);
    let base = 258u32;

    // Truncated 4-byte emoji prefix followed by normal text -> single U+FFFD + text.
    assert_eq!(
        decoder.decode(&[byte_id(0xF0), byte_id(0x9F), base + 1]),
        "\u{FFFD} bye"
    );
    // Stray continuation byte and invalid bytes.
    assert_eq!(
        decoder.decode(&[base, byte_id(0x87), byte_id(0xFF), base + 1]),
        "hi\u{FFFD}\u{FFFD} bye"
    );
    // Broken byte runs separated by <unk> must not be glued into a valid UTF-8 char (C3 A9 = 'é').
    assert_eq!(
        decoder.decode(&[byte_id(0xC3), 1, byte_id(0xA9)]),
        "\u{FFFD}\u{FFFD}"
    );
}

#[test]
fn target_decoder_round_trips_fxtranslate_byte_fallback_encoding() {
    let bytes = byte_fallback_tokenizer(&[("▁", 1), ("▁hello", 1), ("▁world", 1)]);
    let vocab = SpmVocab::from_bytes(&bytes);
    let decoder = TargetDecoder::from_spm_bytes(&bytes).unwrap();

    let input = "😇 @hello->world **__+Q";
    let encoded = vocab.encode_with_eos(input);
    // Confirm fxtranslate emits literal <0xNN> while TargetDecoder reconstructs the original text.
    assert!(vocab.decode(&encoded).contains("<0x"));
    assert_eq!(decoder.decode(&encoded), input);
}

#[test]
fn target_decoder_rejects_malformed_protobuf_without_panicking() {
    // Truncated varint.
    assert!(TargetDecoder::from_spm_bytes(&[0x80]).is_err());
    // Overflowing length-delimited field.
    let mut overflow = vec![0x0a];
    overflow.extend_from_slice(&[0xff; 9]);
    overflow.push(0x01);
    assert!(TargetDecoder::from_spm_bytes(&overflow).is_err());
    // Unsupported wire type (3 = start group).
    assert!(TargetDecoder::from_spm_bytes(&[(1 << 3) | 3]).is_err());
    // Truncated fixed32 field inside a SentencePiece submessage.
    assert!(TargetDecoder::from_spm_bytes(&[0x0a, 0x02, 0x15, 0x00]).is_err());
}
