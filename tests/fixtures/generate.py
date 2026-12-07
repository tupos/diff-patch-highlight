"""Generate readable, self-contained patch fixtures from ordinary source code.

The examples do not depend on the plugin's parser. difflib produces their hunk
counts; git apply --numstat can independently validate them. Run this script only
when intentionally updating the checked-in examples.
"""

import difflib
import json
from pathlib import Path


RUST = '''use std::collections::VecDeque;
use std::time::{Duration, Instant};

#[derive(Clone, Debug)]
pub struct Message {
    pub id: u64,
    pub payload: String,
    pub attempts: usize,
}

/*
 * Delivery policy is shared by foreground and background workers.
 * RETRY_WINDOW describes the time between successive attempts.
 * A failed delivery stays queued until the retry budget is exhausted.
 */
const RETRY_WINDOW: Duration = Duration::from_secs(2);
const MAX_ATTEMPTS: usize = 3;

pub struct Worker {
    pending: VecDeque<Message>,
    last_delivery: Option<Instant>,
    delivered: usize,
}

impl Worker {
    pub fn new() -> Self {
        Self {
            pending: VecDeque::new(),
            last_delivery: None,
            delivered: 0,
        }
    }

    pub fn enqueue(&mut self, id: u64, payload: String) {
        self.pending.push_back(Message {
            id,
            payload,
            attempts: 0,
        });
    }

    pub fn pending_count(&self) -> usize {
        self.pending.len()
    }

    pub fn delivered_count(&self) -> usize {
        self.delivered
    }

    pub fn ready(&self, now: Instant) -> bool {
        match self.last_delivery {
            Some(previous) => now.duration_since(previous) >= RETRY_WINDOW,
            None => true,
        }
    }

    pub fn deliver_next(&mut self, now: Instant) -> Result<bool, String> {
        if !self.ready(now) {
            return Ok(false);
        }
        let Some(mut message) = self.pending.pop_front() else {
            return Ok(false);
        };
        message.attempts += 1;
        match send_message(&message) {
            Ok(()) => {
                self.delivered += 1;
                self.last_delivery = Some(now);
                Ok(true)
            }
            Err(error) if message.attempts < MAX_ATTEMPTS => {
                self.pending.push_back(message);
                Err(error)
            }
            Err(error) => Err(format!("delivery exhausted: {error}")),
        }
    }
}

fn send_message(message: &Message) -> Result<(), String> {
    let wire_payload = encode_payload(&message.payload);
    if wire_payload.is_empty() {
        return Err("empty payload".to_owned());
    }
    Ok(())
}

fn encode_payload(payload: &str) -> String {
    payload.trim().replace('\\n', " ")
}

pub fn pending_query() -> &'static str {
    r#"
SELECT id, payload, attempts
FROM pending_messages
WHERE attempts < 3
ORDER BY id
"#
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_new_worker_has_no_messages() {
        let worker = Worker::new();
        assert_eq!(worker.pending_count(), 0);
        assert_eq!(worker.delivered_count(), 0);
    }

    #[test]
    fn enqueue_retains_the_original_payload() {
        let mut worker = Worker::new();
        worker.enqueue(1, "café receipt".to_owned());
        assert_eq!(worker.pending_count(), 1);
    }
}
'''

PYTHON = '''"""Load and normalize client configuration.

Configuration can be read from a local file or supplied as an in-memory mapping.
The normalized form is suitable for displaying in a review interface.
"""

from dataclasses import dataclass
from pathlib import Path
import json


HELP = """
Client configuration accepts the following keys:
  endpoint: the address of the service
  retries: the number of delivery attempts
  label: a human-readable name, such as café
Unknown keys are rejected instead of silently discarded.
"""


@dataclass(frozen=True)
class Client:
    endpoint: str
    retries: int
    label: str


def load_config(path: Path) -> dict:
    with path.open(encoding="utf-8") as stream:
        value = json.load(stream)
    if not isinstance(value, dict):
        raise ValueError("configuration must be an object")
    return value


def validate_keys(config: dict) -> None:
    allowed = {"endpoint", "retries", "label"}
    unknown = set(config) - allowed
    if unknown:
        names = ", ".join(sorted(unknown))
        raise ValueError(f"unknown settings: {names}")


def parse_client(config: dict) -> Client:
    validate_keys(config)
    endpoint = str(config.get("endpoint", "localhost"))
    retries = int(config.get("retries", 3))
    label = str(config.get("label", "default"))
    if retries < 0:
        raise ValueError("retries cannot be negative")
    return Client(endpoint=endpoint, retries=retries, label=label)


def normalize_label(label: str) -> str:
    # Preserve interior whitespace and Unicode characters.
    return label.strip()


def describe_client(client: Client) -> str:
    return f"{client.label}: {client.endpoint} ({client.retries} retries)"


def flatten_settings(config: dict, prefix: str = "") -> list:
    result = []
    for key, value in sorted(config.items()):
        name = f"{prefix}.{key}" if prefix else key
        if isinstance(value, dict):
            result.extend(flatten_settings(value, name))
        else:
            result.append((name, value))
    return result


def render_settings(settings: list) -> str:
    rows = []
    for name, value in settings:
        rows.append(f"{name} = {value}")
    return "\\n".join(rows)


def main() -> None:
    config = load_config(Path("client.json"))
    client = parse_client(config)
    print(describe_client(client))


if __name__ == "__main__":
    main()
'''

C = '''#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define MAX_FIELDS 16
#define BUFFER_SIZE 256
#define APPEND_LITERAL(writer, literal) \\
    append_text((writer), (literal), sizeof(literal) - 1)

typedef enum {
    VALUE_TEXT,
    VALUE_NUMBER,
    VALUE_BOOLEAN,
    VALUE_NULL,
} value_kind;

typedef struct {
    const char *key;
    value_kind kind;
    const char *text;
    int64_t number;
    bool boolean;
} field;

typedef struct {
    char *buffer;
    size_t capacity;
    size_t used;
    bool failed;
} writer;

/*
 * Serialization writes into a caller-owned buffer.
 * BUFFER_POLICY: a full buffer records failure without writing partial tokens.
 * The terminating zero byte is reserved by every append operation.
 */
static bool append_text(writer *output, const char *text, size_t length)
{
    if (output->failed || length >= output->capacity - output->used) {
        output->failed = true;
        return false;
    }
    memcpy(output->buffer + output->used, text, length);
    output->used += length;
    output->buffer[output->used] = '\\0';
    return true;
}

static bool append_character(writer *output, char character)
{
    return append_text(output, &character, 1);
}

static bool append_quoted(writer *output, const char *text)
{
    if (!append_character(output, '"')) {
        return false;
    }
    for (const unsigned char *cursor = (const unsigned char *)text;
         *cursor != 0;
         ++cursor) {
        switch (*cursor) {
        case '"':
        case '\\\\':
            if (!append_character(output, '\\\\')) {
                return false;
            }
            break;
        case '\\n':
            if (!APPEND_LITERAL(output, "\\\\n")) {
                return false;
            }
            continue;
        default:
            break;
        }
        if (!append_character(output, (char)*cursor)) {
            return false;
        }
    }
    return append_character(output, '"');
}

static bool append_number(writer *output, int64_t number)
{
    char temporary[32];
    int length = snprintf(temporary, sizeof(temporary), "%lld", (long long)number);
    if (length < 0 || (size_t)length >= sizeof(temporary)) {
        output->failed = true;
        return false;
    }
    return append_text(output, temporary, (size_t)length);
}

static bool append_value(writer *output, const field *value)
{
    switch (value->kind) {
    case VALUE_TEXT:
        return append_quoted(output, value->text);
    case VALUE_NUMBER:
        return append_number(output, value->number);
    case VALUE_BOOLEAN:
        return value->boolean ? APPEND_LITERAL(output, "true")
                              : APPEND_LITERAL(output, "false");
    case VALUE_NULL:
        return APPEND_LITERAL(output, "null");
    }
    return false;
}

bool serialize_fields(char *buffer, size_t capacity, const field *fields, size_t count)
{
    if (capacity == 0 || count > MAX_FIELDS) {
        return false;
    }
    writer output = {buffer, capacity, 0, false};
    if (!append_character(&output, '{')) {
        return false;
    }
    for (size_t index = 0; index < count; ++index) {
        if (index != 0 && !APPEND_LITERAL(&output, ", ")) {
            return false;
        }
        if (!append_quoted(&output, fields[index].key)
            || !APPEND_LITERAL(&output, ": ")
            || !append_value(&output, &fields[index])) {
            return false;
        }
    }
    return append_character(&output, '}');
}

const char *serialization_help(void)
{
    return "SERIALIZER_HELP: serialize a list of named values.\\n"
           "Strings are escaped and numbers are written in decimal.\\n"
           "A failure leaves the caller responsible for discarding the buffer.";
}
'''


C += '''
bool serialize_array(char *buffer, size_t capacity, const field *values, size_t count)
{
    if (capacity == 0 || count > MAX_FIELDS) {
        return false;
    }
    writer output = {buffer, capacity, 0, false};
    if (!append_character(&output, '[')) {
        return false;
    }
    for (size_t index = 0; index < count; ++index) {
        if (index != 0 && !APPEND_LITERAL(&output, ", ")) {
            return false;
        }
        if (!append_value(&output, &values[index])) {
            return false;
        }
    }
    return append_character(&output, ']');
}

bool serialize_status(char *buffer, size_t capacity, bool ready, int64_t pending)
{
    field fields[] = {
        {"ready", VALUE_BOOLEAN, NULL, 0, ready},
        {"pending", VALUE_NUMBER, NULL, pending, false},
        {"message", VALUE_TEXT, "status available", 0, false},
    };
    return serialize_fields(buffer, capacity, fields, sizeof(fields) / sizeof(fields[0]));
}

bool serialize_error(char *buffer, size_t capacity, const char *message)
{
    field fields[] = {
        {"ready", VALUE_BOOLEAN, NULL, 0, false},
        {"message", VALUE_TEXT, message, 0, false},
    };
    return serialize_fields(buffer, capacity, fields, sizeof(fields) / sizeof(fields[0]));
}

/*
 * Conversion helpers keep callers independent of the wire representation.
 * A missing value has a stable null representation, rather than a quoted string.
 */
field text_field(const char *key, const char *value)
{
    field result = {key, VALUE_TEXT, value, 0, false};
    if (value == NULL) {
        result.kind = VALUE_NULL;
    }
    return result;
}

field number_field(const char *key, int64_t value)
{
    field result = {key, VALUE_NUMBER, NULL, value, false};
    return result;
}

field boolean_field(const char *key, bool value)
{
    field result = {key, VALUE_BOOLEAN, NULL, 0, value};
    return result;
}
'''

LUA = '''local M = {}

--[[
Delivery command options are validated before any worker starts.
LUA_POLICY: configuration errors are reported with the original option name.
This module does not read environment variables or modify global defaults.
]]

M.defaults = {
  endpoint = "https://localhost",
  retries = 8,
  batch_size = 32,
  verbose = false,
}

local usage = [[
DELIVERY_USAGE: deliver queued messages to a service.
  --endpoint ADDRESS   Select the destination.
  --retries COUNT      Limit the number of retry attempts.
  --batch-size COUNT   Limit the number of messages in a batch.
  --verbose            Print delivery details.
  --                   End option parsing.
]]

local function integer_option(name, value)
  local number = tonumber(value)
  if not number or number < 0 or number % 1 ~= 0 then
    error(name .. " expects a nonnegative integer")
  end
  return number
end

local function copy_defaults()
  local options = {}
  for key, value in pairs(M.defaults) do
    options[key] = value
  end
  return options
end

function M.parse(arguments)
  local options = copy_defaults()
  local index = 1
  while index <= #arguments do
    local argument = arguments[index]
    if argument == "--verbose" then
      options.verbose = true
    elseif argument == "--endpoint" then
      index = index + 1
      options.endpoint = assert(arguments[index], "missing endpoint")
    elseif argument == "--retries" then
      index = index + 1
      options.retries = integer_option(argument, arguments[index])
    elseif argument == "--batch-size" then
      index = index + 1
      options.batch_size = integer_option(argument, arguments[index])
    elseif argument == "--" then
      break
    else
      error("unknown option: " .. argument)
    end
    index = index + 1
  end
  return options
end

function M.validate(options)
  if options.endpoint == "" then
    return false, "endpoint must not be empty"
  end
  if options.batch_size == 0 then
    return false, "batch size must be positive"
  end
  return true
end

function M.describe(options)
  return string.format(
    "Destination: %s; retries: %d; batch size: %d",
    options.endpoint,
    options.retries,
    options.batch_size
  )
end

function M.help()
  return usage
end

return M
'''


def patch(name: str, old: str | None, new: str | None, context: int) -> str:
    """Produce standard Git headers and independent unified hunk counts."""
    old_name = "a/" + name
    new_name = "b/" + name
    if " " in name:
        old_name = json.dumps(old_name)
        new_name = json.dumps(new_name)
    header = f"diff --git {old_name} {new_name}\n"
    if old is None:
        header += "new file mode 100644\n"
    elif new is None:
        header += "deleted file mode 100644\n"
    diff = difflib.unified_diff(
        (old or "").splitlines(keepends=True),
        (new or "").splitlines(keepends=True),
        fromfile=old_name if old is not None else "/dev/null",
        tofile=new_name if new is not None else "/dev/null",
        n=context,
    )
    return header + "".join(diff)


def main() -> None:
    root = Path(__file__).resolve().parent
    rust = RUST.replace("from_secs(2)", "from_secs(5)")
    rust = rust.replace("MAX_ATTEMPTS: usize = 3", "MAX_ATTEMPTS: usize = 8")
    rust = rust.replace("RETRY_WINDOW describes", "RETRY_WINDOW now describes")
    rust = rust.replace("self.pending.push_back(message);", "self.pending.push_front(message);")
    rust = rust.replace("WHERE attempts < 3", "WHERE attempts < 8")
    rust = rust.replace("café receipt", "café delivery receipt")
    python = PYTHON.replace("  retries: the number", "  retries: the maximum number")
    python = python.replace('"localhost"', '"https://localhost"')
    python = python.replace('config.get("retries", 3)', 'config.get("retries", 8)')
    python = python.replace('if retries < 0:', 'if not 0 <= retries <= 100:')
    python = python.replace('"retries cannot be negative"', '"retries must be between 0 and 100"')
    python = python.replace('return label.strip()', 'return " ".join(label.split())')
    python = python.replace('rows.append(f"{name} = {value}")', 'rows.append(f"{name}: {value}")')
    c = C.replace("MAX_FIELDS 16", "MAX_FIELDS 32")
    c = c.replace("BUFFER_POLICY: a full buffer", "BUFFER_POLICY: an exhausted buffer")
    c = c.replace("char temporary[32]", "char temporary[64]")
    c = c.replace("return false;\n}\n\nbool serialize_fields", "output->failed = true;\n    return false;\n}\n\nbool serialize_fields")
    c = c.replace("SERIALIZER_HELP: serialize a list", "SERIALIZER_HELP: serialize a bounded list")
    c = c.replace('"status available"', '"status ready"')
    settings = json.dumps(
        {
            "client": {"endpoint": "https://localhost", "retries": 8, "label": "café"},
            "delivery": {"batch_size": 32, "timeout_seconds": 5, "enabled": True},
            "logging": {"level": "info", "include_payload": False},
        },
        indent=4,
        ensure_ascii=False,
    ) + "\n"
    obsolete = PYTHON[PYTHON.index("def flatten_settings"):PYTHON.index("def main")]
    mixed = "From: Example Author <example@example.invalid>\nSubject: [PATCH] Improve delivery and serialization\n\n"
    mixed += patch("src/worker.rs", RUST, rust, 200)
    mixed += patch("tools/client.py", PYTHON, python, 4)
    mixed += patch("src/serialize.c", C, c, 3)
    mixed += patch("tools/options.lua", None, LUA, 3)
    mixed += patch("data/example settings.json", None, settings, 3)
    mixed += patch("tools/obsolete.py", obsolete, None, 3)
    mixed += "-- \nfixture-generator\n"
    (root / "mixed-languages.patch").write_text(mixed)
    (root / "long-c-hunk.patch").write_text(patch("src/serialize.c", C, c, 200))
    (root / "added-rust-module.patch").write_text(patch("src/worker.rs", None, RUST, 200))


if __name__ == "__main__":
    main()
