//! Renders Nix expressions in the style of nixfmt (RFC 166), so that the
//! generated files do not change when formatted with nixfmt.

use std::str::FromStr;

use anyhow::{format_err, Error};
use cargo_platform::{Cfg, CfgExpr};
use itertools::Itertools;

use super::escape_nix_string;

/// The maximum line width of nixfmt. nixfmt does not count the indentation
/// of a line towards it.
const LINE_WIDTH: usize = 100;

/// Whether `text`, starting at column `column` of a line indented by
/// `indent` and followed by `suffix` more characters on the same line, fits
/// within `LINE_WIDTH`.
fn fits(indent: usize, column: usize, text: &str, suffix: usize) -> bool {
    column - indent + text.chars().count() + suffix <= LINE_WIDTH
}

/// A boolean Nix expression for a cfg expression, which is rendered on one
/// line or broken over several lines like nixfmt does.
#[derive(Debug)]
enum CfgDoc {
    /// An expression that is never broken, e.g. `(target."unix" or false)`.
    Atom(String),
    /// A parenthesized expression: the items joined with `op`.
    Parens {
        op: &'static str,
        items: Vec<CfgDoc>,
    },
    /// `!` followed by an atom or a parenthesized expression.
    Not(Box<CfgDoc>),
}

impl CfgDoc {
    /// `(<expr>)`, which nixfmt breaks like a parenthesized expression with
    /// one operand. The `builtins.elem` applications are atoms instead: nixfmt
    /// breaks them differently, but only for values that are unrealistically
    /// long (around 60 characters or more).
    fn parenthesized(expr: String) -> CfgDoc {
        CfgDoc::Parens {
            op: "",
            items: vec![CfgDoc::Atom(expr)],
        }
    }

    fn from_cfg(cfg: &CfgExpr) -> CfgDoc {
        fn target(target_name: &str) -> String {
            escape_nix_string(target_name.strip_prefix("target_").unwrap_or(target_name))
        }

        match cfg {
            // Stable rustc never sets the bare `target_has_atomic` (only
            // nightly does), and `target.has_atomic` is a list of widths.
            CfgExpr::Value(Cfg::Name(name)) if name.as_str() == "target_has_atomic" => {
                CfgDoc::Atom("false".to_string())
            }
            CfgExpr::Value(Cfg::Name(name)) => {
                CfgDoc::parenthesized(format!("target.{} or false", target(name.as_str())))
            }
            CfgExpr::Value(Cfg::KeyPair(key, value)) => {
                let escaped_value = escape_nix_string(value);
                CfgDoc::Atom(if key == "feature" {
                    format!("(builtins.elem {} features)", escaped_value)
                } else if key == "target_feature" {
                    format!("(builtins.elem {} targetFeatures)", escaped_value)
                } else if key == "target_family" {
                    format!(
                        "(builtins.elem {} target.{})",
                        escaped_value,
                        target(key.as_str())
                    )
                } else if key == "target_has_atomic" {
                    // rustc sets `target_has_atomic` once per supported width.
                    format!(
                        "(builtins.elem {} (target.{} or [ ]))",
                        escaped_value,
                        target(key.as_str())
                    )
                } else {
                    return CfgDoc::parenthesized(format!(
                        "{} == target.{} or null",
                        escaped_value,
                        target(key.as_str())
                    ));
                })
            }
            CfgExpr::True => CfgDoc::Atom("true".to_string()),
            CfgExpr::False => CfgDoc::Atom("false".to_string()),
            CfgExpr::Not(expr) => {
                // `(!<operand>)`, where the operand is an atom or a
                // parenthesized expression.
                CfgDoc::Parens {
                    op: "",
                    items: vec![CfgDoc::Not(Box::new(CfgDoc::from_cfg(expr)))],
                }
            }
            CfgExpr::All(expressions) if expressions.is_empty() => CfgDoc::Atom("true".to_string()),
            CfgExpr::Any(expressions) if expressions.is_empty() => {
                CfgDoc::Atom("false".to_string())
            }
            CfgExpr::All(expressions) => CfgDoc::Parens {
                op: "&&",
                items: expressions.iter().map(CfgDoc::from_cfg).collect(),
            },
            CfgExpr::Any(expressions) => CfgDoc::Parens {
                op: "||",
                items: expressions.iter().map(CfgDoc::from_cfg).collect(),
            },
        }
    }

    /// Renders the expression on one line.
    fn inline(&self) -> String {
        match self {
            CfgDoc::Atom(atom) => atom.clone(),
            CfgDoc::Parens { op, items } => format!(
                "({})",
                items.iter().map(CfgDoc::inline).join(&format!(" {} ", op))
            ),
            CfgDoc::Not(operand) => format!("!{}", operand.inline()),
        }
    }

    /// Renders the expression starting at `column` of a line indented by
    /// `indent` and followed by `suffix` more characters on the same line:
    /// on one line if it fits, otherwise broken like nixfmt does.
    fn render(&self, indent: usize, column: usize, suffix: usize) -> String {
        let inline = self.inline();
        if fits(indent, column, &inline, suffix) {
            return inline;
        }
        match self {
            CfgDoc::Atom(_) => inline,
            CfgDoc::Parens { op, items } => {
                // First, nixfmt tries the operands on one line of their own
                // between the parentheses.
                let operands = items.iter().map(CfgDoc::inline).join(&format!(" {} ", op));
                if fits(indent + 2, indent + 2, &operands, 0) {
                    return format!(
                        "(\n{}{}\n{})",
                        " ".repeat(indent + 2),
                        operands,
                        " ".repeat(indent)
                    );
                }
                // Otherwise, one operand per line.
                let mut result = "(\n".to_string();
                for (i, item) in items.iter().enumerate() {
                    let prefix = if i == 0 {
                        String::new()
                    } else {
                        format!("{} ", op)
                    };
                    result.push_str(&" ".repeat(indent + 2));
                    result.push_str(&prefix);
                    result.push_str(&item.render(indent + 2, indent + 2 + prefix.len(), 0));
                    result.push('\n');
                }
                result.push_str(&" ".repeat(indent));
                result.push(')');
                result
            }
            CfgDoc::Not(operand) => format!("!{}", operand.render(indent, column + 1, suffix)),
        }
    }
}

/// Parses a dependency target, either `cfg(...)` or a target name.
fn parse_target(target: &str) -> Result<CfgDoc, Error> {
    match target
        .strip_prefix("cfg(")
        .and_then(|t| t.strip_suffix(')'))
    {
        Some(cfg) => {
            let expr = CfgExpr::from_str(cfg)
                .map_err(|e| format_err!("Could not parse '{}': {}", cfg, e))?;
            Ok(CfgDoc::from_cfg(&expr))
        }
        None => Ok(CfgDoc::parenthesized(format!(
            "target.name == {}",
            escape_nix_string(target)
        ))),
    }
}

/// Renders a cfg expression as a Nix expression on one line.
#[cfg(test)]
pub fn cfg_to_nix_expr(cfg: &CfgExpr) -> String {
    CfgDoc::from_cfg(cfg).inline()
}

/// Renders the binding `target = { target, features }: <expr>;` for a
/// dependency target (`cfg(...)` or a target name) as nixfmt does, for a
/// line indented by `indent`. The first line is not indented.
pub fn target_binding(target: &str, indent: usize) -> Result<String, Error> {
    let doc = parse_target(target)?;
    let inline = format!("target = {{ target, features }}: {};", doc.inline());
    if fits(indent, indent, &inline, 0) {
        return Ok(inline);
    }
    let body_indent = " ".repeat(indent + 2);
    Ok(format!(
        "target =\n{body_indent}{{ target, features }}:\n{body_indent}{};",
        doc.render(indent + 2, indent + 2, 1)
    ))
}

/// Renders a JSON value as a Nix expression that starts at `column` of a
/// line indented by `indent` and is followed by `suffix` more characters on
/// the same line, as nixfmt does: attribute sets with attributes and lists
/// with more than one element have one item per line.
pub fn value(value: &serde_json::Value, indent: usize, column: usize, suffix: usize) -> String {
    use serde_json::Value;
    match value {
        Value::Null => "null".to_string(),
        Value::Bool(b) => b.to_string(),
        Value::Number(n) => n.to_string(),
        Value::String(s) => escape_nix_string(s),
        Value::Array(items) => list(
            &items.iter().map(Item::Value).collect::<Vec<_>>(),
            indent,
            column,
            suffix,
        ),
        Value::Object(map) if map.is_empty() => "{ }".to_string(),
        Value::Object(map) => {
            let mut result = "{\n".to_string();
            for (key, item) in map {
                result.push_str(&" ".repeat(indent + 2));
                result.push_str(&binding(&attr_name(key), item, indent + 2));
                result.push('\n');
            }
            result.push_str(&" ".repeat(indent));
            result.push('}');
            result
        }
    }
}

/// Renders `name = <value>;` for a line indented by `indent`. The first line
/// is not indented.
pub fn binding(name: &str, item: &serde_json::Value, indent: usize) -> String {
    binding_with(name, indent, |indent, column, suffix| {
        value(item, indent, column, suffix)
    })
}

/// Renders `name = <value>;` for a line indented by `indent`, with the value
/// rendered by `render(indent, column, suffix)` (see `value`). The first line
/// is not indented.
///
/// Like nixfmt, puts the value on the next line if it does not fit after
/// `name = `, or, for a value over several lines, if its first line does not.
fn binding_with(
    name: &str,
    indent: usize,
    render: impl Fn(usize, usize, usize) -> String,
) -> String {
    let column = indent + name.chars().count() + " = ".len();
    let rendered = render(indent, column, 1);
    let fits_after_name = match rendered.split_once('\n') {
        None => fits(indent, column, &rendered, 1),
        Some((first_line, _)) => fits(indent, column, first_line, 0),
    };
    if fits_after_name {
        format!("{} = {};", name, rendered)
    } else {
        let value_indent = indent + 2;
        format!(
            "{} =\n{}{};",
            name,
            " ".repeat(value_indent),
            render(value_indent, value_indent, 1)
        )
    }
}

/// Renders the first line(s) of the binding `name = <open>`, where `open`
/// starts a value over several lines, e.g. `rec {`, for a line indented by
/// `indent`. Like nixfmt, puts `open` on the next line if it does not fit;
/// then the following lines of the value are indented by
/// `attr_open_extra_indent` (2) more spaces.
pub fn attr_open(name: &str, open: &str, indent: usize) -> String {
    if attr_open_extra_indent(name, open, indent) == 0 {
        format!("{} = {}", name, open)
    } else {
        format!("{} =\n{}{}", name, " ".repeat(indent + 2), open)
    }
}

/// The additional indentation of the lines after `attr_open`.
pub fn attr_open_extra_indent(name: &str, open: &str, indent: usize) -> usize {
    if fits(indent, indent, &format!("{} = {}", name, open), 0) {
        0
    } else {
        2
    }
}

/// An element of a list.
enum Item<'a> {
    /// A JSON value, rendered as a Nix value.
    Value(&'a serde_json::Value),
    /// Nix code, e.g. a path.
    Code(&'a str),
}

impl Item<'_> {
    fn is_scalar(&self) -> bool {
        match self {
            Item::Value(value) => !(value.is_array() || value.is_object()),
            Item::Code(_) => true,
        }
    }

    fn render(&self, indent: usize, column: usize, suffix: usize) -> String {
        match self {
            Item::Value(item) => value(item, indent, column, suffix),
            Item::Code(code) => code.to_string(),
        }
    }
}

/// Renders a list as nixfmt does: `[ ]`, `[ item ]` if it fits on the line,
/// otherwise one item per line.
fn list(items: &[Item], indent: usize, column: usize, suffix: usize) -> String {
    match items {
        [] => return "[ ]".to_string(),
        [item] if item.is_scalar() => {
            let inline = format!("[ {} ]", item.render(indent, column + 2, 2 + suffix));
            if fits(indent, column, &inline, suffix) {
                return inline;
            }
        }
        _ => {}
    }
    let mut result = "[\n".to_string();
    for item in items {
        result.push_str(&" ".repeat(indent + 2));
        result.push_str(&item.render(indent + 2, indent + 2, 0));
        result.push('\n');
    }
    result.push_str(&" ".repeat(indent));
    result.push(']');
    result
}

/// Renders `name = [ ... ];` with the given Nix code as elements, for a line
/// indented by `indent`. The first line is not indented.
pub fn code_list_binding(name: &str, items: &[&str], indent: usize) -> String {
    let items = items
        .iter()
        .map(|code| Item::Code(code))
        .collect::<Vec<_>>();
    binding_with(name, indent, |indent, column, suffix| {
        list(&items, indent, column, suffix)
    })
}

/// Returns `name` as a Nix attribute name: quoted unless it is a plain
/// identifier.
pub fn attr_name(name: &str) -> String {
    const KEYWORDS: &[&str] = &[
        "assert", "else", "if", "in", "inherit", "let", "or", "rec", "then", "with",
    ];
    let mut chars = name.chars();
    let is_identifier = chars
        .next()
        .map(|c| c.is_ascii_alphabetic() || c == '_')
        .unwrap_or(false)
        && chars.all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-' || c == '\'')
        && !KEYWORDS.contains(&name);
    if is_identifier {
        name.to_string()
    } else {
        escape_nix_string(name)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ident(name: &str) -> cargo_platform::Ident {
        cargo_platform::Ident {
            name: name.to_string(),
            raw: false,
        }
    }

    fn name(value: &str) -> CfgExpr {
        CfgExpr::Value(Cfg::Name(ident(value)))
    }

    fn kv(key: &str, value: &str) -> CfgExpr {
        CfgExpr::Value(Cfg::KeyPair(ident(key), value.to_string()))
    }

    #[test]
    fn test_cfg_to_nix_expr() {
        assert_eq!(
            "(target.\"unix\" or false)",
            &cfg_to_nix_expr(&name("unix"))
        );
        assert_eq!(
            "((builtins.elem \"aes\" targetFeatures) && (builtins.elem \"foo\" features))",
            &cfg_to_nix_expr(&CfgExpr::All(vec![
                kv("target_feature", "aes"),
                kv("feature", "foo")
            ]))
        );
        assert_eq!(
            "(builtins.elem \"unix\" target.\"family\")",
            &cfg_to_nix_expr(&kv("target_family", "unix"))
        );
        assert_eq!(
            "(\"linux\" == target.\"os\" or null)",
            &cfg_to_nix_expr(&kv("target_os", "linux"))
        );
        assert_eq!(
            "(builtins.elem \"64\" (target.\"has_atomic\" or [ ]))",
            &cfg_to_nix_expr(&kv("target_has_atomic", "64"))
        );
        assert_eq!(
            "(!(builtins.elem \"ptr\" (target.\"has_atomic\" or [ ])))",
            &cfg_to_nix_expr(&CfgExpr::Not(Box::new(kv("target_has_atomic", "ptr"))))
        );
        assert_eq!("false", &cfg_to_nix_expr(&name("target_has_atomic")));
        assert_eq!(
            "(!(\"linux\" == target.\"os\" or null))",
            &cfg_to_nix_expr(&CfgExpr::Not(Box::new(kv("target_os", "linux"))))
        );
        assert_eq!(
            "(!((target.\"unix\" or false) || (target.\"windows\" or false)))",
            &cfg_to_nix_expr(&CfgExpr::Not(Box::new(CfgExpr::Any(vec![
                name("unix"),
                name("windows")
            ]))))
        );
        assert_eq!(
            "((target.\"unix\" or false) || (\"linux\" == target.\"os\" or null))",
            &cfg_to_nix_expr(&CfgExpr::Any(vec![name("unix"), kv("target_os", "linux")]))
        );
        assert_eq!(
            "((target.\"unix\" or false) && (\"linux\" == target.\"os\" or null))",
            &cfg_to_nix_expr(&CfgExpr::All(vec![name("unix"), kv("target_os", "linux")]))
        );
        assert_eq!("true", &cfg_to_nix_expr(&CfgExpr::All(vec![])));
        assert_eq!("false", &cfg_to_nix_expr(&CfgExpr::Any(vec![])));
    }

    #[test]
    fn test_target_binding() {
        assert_eq!(
            target_binding("cfg(unix)", 12).unwrap(),
            "target = { target, features }: (target.\"unix\" or false);"
        );
        assert_eq!(
            target_binding("x86_64-unknown-linux-gnu", 12).unwrap(),
            "target = { target, features }: (target.name == \"x86_64-unknown-linux-gnu\");"
        );
        assert_eq!(
            target_binding(
                "cfg(any(target_os = \"linux\", target_os = \"android\", target_os = \"freebsd\"))",
                12
            )
            .unwrap(),
            r#"target =
              { target, features }:
              (
                ("linux" == target."os" or null)
                || ("android" == target."os" or null)
                || ("freebsd" == target."os" or null)
              );"#
        );
        assert_eq!(
            target_binding(
                "cfg(all(not(any(target_arch = \"x86_64\", target_arch = \"aarch64\", target_arch = \"riscv64\")), unix))",
                12
            )
            .unwrap(),
            r#"target =
              { target, features }:
              (
                (
                  !(
                    ("x86_64" == target."arch" or null)
                    || ("aarch64" == target."arch" or null)
                    || ("riscv64" == target."arch" or null)
                  )
                )
                && (target."unix" or false)
              );"#
        );
    }

    #[test]
    fn test_value() {
        let value = serde_json::json!({
            "opt-level": "z",
            "debug": 1,
            "lto": true,
            "package": { "*": { "debug": false }, "in": {} },
            "list": ["a", null],
            "one": ["a"],
            "none": [],
        });
        assert_eq!(
            super::value(&value, 2, 10, 1),
            r#"{
    debug = 1;
    list = [
      "a"
      null
    ];
    lto = true;
    none = [ ];
    one = [ "a" ];
    opt-level = "z";
    package = {
      "*" = {
        debug = false;
      };
      "in" = { };
    };
  }"#
        );
    }

    #[test]
    fn test_single_item_list_width() {
        let short = serde_json::json!(["x".repeat(80)]);
        assert_eq!(
            binding("a", &short, 2),
            format!("a = [ \"{}\" ];", "x".repeat(80))
        );
        let long = serde_json::json!(["x".repeat(90)]);
        assert_eq!(
            binding("a", &long, 2),
            format!("a = [\n    \"{}\"\n  ];", "x".repeat(90))
        );
    }

    #[test]
    fn test_target_binding_operands_on_own_line() {
        // The operands fit on one line between the parentheses.
        assert_eq!(
            target_binding(
                "cfg(any(target_os = \"ios\", target_os = \"tvos\", target_os = \"aix\"))",
                12
            )
            .unwrap(),
            r#"target =
              { target, features }:
              (
                ("ios" == target."os" or null) || ("tvos" == target."os" or null) || ("aix" == target."os" or null)
              );"#
        );
    }

    #[test]
    fn test_target_binding_long_comparison() {
        let value = "v".repeat(75);
        assert_eq!(
            target_binding(
                &format!("cfg(any(unix, target_os = \"{value}\", not(target_os = \"{value}\")))"),
                6
            )
            .unwrap(),
            format!(
                r#"target =
        {{ target, features }}:
        (
          (target."unix" or false)
          || (
            "{value}" == target."os" or null
          )
          || (
            !(
              "{value}" == target."os" or null
            )
          )
        );"#
            )
        );
    }

    #[test]
    fn test_binding_long_name() {
        let name = escape_nix_string(&"k".repeat(95));
        assert_eq!(
            binding(&name, &serde_json::json!(["x", "y"]), 4),
            format!("{name} =\n      [\n        \"x\"\n        \"y\"\n      ];")
        );
        assert_eq!(
            binding(&name, &serde_json::json!("x"), 4),
            format!("{name} =\n      \"x\";")
        );
    }

    #[test]
    fn test_attr_open() {
        let short = escape_nix_string(&"k".repeat(90));
        assert_eq!(attr_open(&short, "rec {", 6), format!("{short} = rec {{"));
        assert_eq!(attr_open_extra_indent(&short, "rec {", 6), 0);
        let long = escape_nix_string(&"k".repeat(91));
        assert_eq!(
            attr_open(&long, "rec {", 6),
            format!("{long} =\n        rec {{")
        );
        assert_eq!(attr_open_extra_indent(&long, "rec {", 6), 2);
    }
}
