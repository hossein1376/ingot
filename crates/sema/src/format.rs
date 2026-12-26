//! Section 35's format-string grammar, shared by the checker and code generator.
//! Offsets refer to decoded bytes. Only the checker maps them to source spans.

use std::ops::Range;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Alignment {
    Left,
    Right,
}

/// The runtime accepts the ASCII conversion letter, or zero for no conversion.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Conv {
    HexLower = b'x',
    HexUpper = b'X',
    Binary = b'b',
    Octal = b'o',
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Spec {
    pub alignment: Option<Alignment>,
    pub zero: bool,
    pub width: i64,
    pub precision: Option<i64>,
    pub conv: Option<Conv>,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Part {
    Literal(Vec<u8>),
    Field { range: Range<usize>, spec: Spec },
}

#[derive(Debug, PartialEq, Eq)]
pub enum Error {
    Malformed(Range<usize>),
    WidthOverflow(Range<usize>),
    PrecisionOverflow(Range<usize>),
}

/// Recognize {}, {:spec}, {{ and }}. Coalesce adjacent literal bytes so
/// escape pairs never add runtime writes.
pub fn parse(bytes: &[u8]) -> Result<Vec<Part>, Error> {
    let mut parts = Vec::new();
    let mut literal = Vec::new();
    let mut i = 0;
    while i < bytes.len() {
        let start = i;
        let b = bytes[i];
        i += 1;
        if !matches!(b, b'{' | b'}') {
            literal.push(b);
        } else if bytes.get(i) == Some(&b) {
            literal.push(b);
            i += 1;
        } else if b == b'}' {
            return Err(Error::Malformed(start..i));
        } else {
            if !literal.is_empty() {
                parts.push(Part::Literal(std::mem::take(&mut literal)));
            }
            let (spec, end) = field(bytes, start)?;
            i = end;
            parts.push(Part::Field {
                range: start..i,
                spec,
            });
        }
    }
    if !literal.is_empty() {
        parts.push(Part::Literal(literal));
    }
    Ok(parts)
}

fn digits(bytes: &[u8], i: &mut usize) -> Option<i64> {
    let mut value = Some(0_i64);
    while let Some(&digit @ b'0'..=b'9') = bytes.get(*i) {
        value = value.and_then(|n| n.checked_mul(10)?.checked_add(i64::from(digit - b'0')));
        *i += 1;
    }
    value
}

fn field(bytes: &[u8], start: usize) -> Result<(Spec, usize), Error> {
    let mut i = start + 1;
    if bytes.get(i) == Some(&b'}') {
        return Ok((Spec::default(), i + 1));
    }
    if bytes.get(i) != Some(&b':') {
        return Err(Error::Malformed(start..i));
    }
    i += 1;
    let alignment = match bytes.get(i) {
        Some(b'<') => Some(Alignment::Left),
        Some(b'>') => Some(Alignment::Right),
        _ => None,
    };
    i += usize::from(alignment.is_some());
    let zero = bytes.get(i) == Some(&b'0');
    i += usize::from(zero);
    let width = digits(bytes, &mut i);
    let precision = if bytes.get(i) == Some(&b'.') {
        i += 1;
        if !bytes.get(i).is_some_and(u8::is_ascii_digit) {
            return Err(Error::Malformed(start..i));
        }
        digits(bytes, &mut i).map(Some)
    } else {
        Some(None)
    };
    let conv = match bytes.get(i) {
        Some(b'x') => Some(Conv::HexLower),
        Some(b'X') => Some(Conv::HexUpper),
        Some(b'b') => Some(Conv::Binary),
        Some(b'o') => Some(Conv::Octal),
        _ => None,
    };
    i += usize::from(conv.is_some());
    if bytes.get(i) != Some(&b'}') {
        return Err(Error::Malformed(start..i));
    }
    i += 1;
    let width = width.ok_or(Error::WidthOverflow(start..i))?;
    let precision = precision.ok_or(Error::PrecisionOverflow(start..i))?;
    Ok((
        Spec {
            alignment,
            zero,
            width,
            precision,
            conv,
        },
        i,
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn braces_and_binary_literals_keep_decoded_field_ranges() {
        assert_eq!(
            parse(b"\xff{{a}}{:>08X}{:<32x}\0").unwrap(),
            vec![
                Part::Literal(b"\xff{a}".to_vec()),
                Part::Field {
                    range: 6..13,
                    spec: Spec {
                        alignment: Some(Alignment::Right),
                        zero: true,
                        width: 8,
                        conv: Some(Conv::HexUpper),
                        precision: None,
                    },
                },
                Part::Field {
                    range: 13..20,
                    spec: Spec {
                        alignment: Some(Alignment::Left),
                        width: 32,
                        conv: Some(Conv::HexLower),
                        ..Spec::default()
                    },
                },
                Part::Literal(vec![0]),
            ]
        );
    }

    #[test]
    fn width_is_checked_without_a_limit_on_the_number_of_leading_zeros() {
        let input = b"{:000000000000000000009223372036854775807o}";
        assert_eq!(
            parse(input),
            Ok(vec![Part::Field {
                range: 0..input.len(),
                spec: Spec {
                    zero: true,
                    width: i64::MAX,
                    conv: Some(Conv::Octal),
                    ..Spec::default()
                },
            }])
        );
        let too_wide = b"T{:9223372036854775808b}";
        assert_eq!(
            parse(too_wide),
            Err(Error::WidthOverflow(1..too_wide.len()))
        );
    }

    #[test]
    fn malformed_fields_stop_before_the_unexpected_byte() {
        for (bytes, range) in [
            (&b"a}}}"[..], 3..4),
            (b"{", 0..1),
            (b"{a}", 0..1),
            (b"{:>8.x}", 0..5),
            (b"{{{:04b", 2..7),
            (b"{:1x3}", 0..4),
        ] {
            assert_eq!(parse(bytes), Err(Error::Malformed(range)));
        }
    }
}
