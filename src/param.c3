module terminfo;

import std::collections::deque;
import std::core::string;
import std::io;

excuse
{
	UNEXPECTED_CHARACTER,
	EXPECTED_PARAM,
	EXPECTED_INTEGER,
	EXPECTED_STRING,
	INVALID_PARAMETER,
	INVALID_VAR_NAME,
	NOT_IN_IF_STATEMENT,
	IF_STATEMENT_INCOMPLETE,
	STACK_FULL
}

alias TerminfoFormatOutFn = fn void(void* udata, String str);
alias TerminfoFormatPadFn = fn void(void* udata, sz n, bool force, bool scale);

const STACK_SIZE @local = 128;

struct TerminfoState
{
	Param[26] static_vars;

	TerminfoFormatOutFn out;
	void* out_udata;
	TerminfoFormatPadFn pad;
	void* pad_udata;
}

enum ParamType @local
{
	INTEGER,
	STRING
}

struct Param @local
{
	ParamType type;
	union val
	{
		String str; // Points to caller memory
		long integer;
	}
}

fn void TerminfoState.init(
	&self,
	TerminfoFormatOutFn out,
	void* out_udata,
	TerminfoFormatPadFn pad,
	void* pad_udata
)
{
	mem::set(&self.static_vars, 0, self.static_vars.len * Param::size);

	self.out = out;
	self.out_udata = out_udata;
	self.pad = pad;
	self.pad_udata = pad_udata;
}

fn void? stack_push(Param[] stack, sz* stack_len, Param p) @local @inline
{
	if (stack.len == *stack_len) return STACK_FULL~;
	stack[(*stack_len)++] = p;
}

fn Param? stack_pop(Param[] stack, sz* stack_len) @local @inline
{
	if (*stack_len == 0) return EXPECTED_PARAM~;
	return stack[--(*stack_len)];
}

<*

*>
macro void? format(TerminfoState* state, String str, ...)
{
	$if $vaarg.len > 9:
		$error("Too many parameters for capability!");
	$endif

	var $raw_params = { ...$vaarg };
	Param[$vaarg.len] params;

	$foreach $i, $p : $raw_params:
		$if types::is_numerical($Typeof($p)):
			params[$i].type = INTEGER;
			params[$i].val.integer = (long)$p;
		$endif
		$if $Typeof($p) == String:
			params[$i].type = STRING;
			params[$i].val.str = $p;
		$endif
	$endforeach

	if (str.len == 0) return;

	Param[26] dyn_vars;
	Param[STACK_SIZE] stack; // Parameter stack
	sz stack_len = 0;

	char[32] buf;

	Formatter fmt;
	char* ptr = &str[0];

	fmt.init(fn (udata, c)
	{
		TerminfoState* state = udata;
		state.out(state.out_udata, (String)(&c)[:1]);
	}, state);

	char* lookback  = null;
	sz lookback_len = 0;

	// Used to differentiate %- from %- flag in integer format
	bool colon      = false;
	int if_depth    = 0;
	bool if_true    = false;
	bool keep_going = false;

	while (*ptr != '\0')
	{
		bool consumed  = true;
		bool op_prefix = *ptr == '%';

		if (op_prefix || keep_going)
		{
			char op = *++ptr;

			switch (op)
			{
				case '%':
					state.out(state.out_udata, "%");
				case 'd':
					// Print integer with printf like semantics
					Param p = stack_pop(&stack, &stack_len)!;

					if (p.type != INTEGER) return EXPECTED_INTEGER~;

					if (lookback == null) lookback = ptr - 1;
					lookback_len++;
					ptr++;

					String s;

					if (lookback[1] == ':')
					{
						// Must remove the ':'
						s = (String)io::bprintf(
							&buf,
							"%%%s",
							(String)lookback[2:lookback_len - 1]
						)!;
					}
					else
					{
						s = (String)lookback[:++lookback_len];
					}

					fmt.printf(s, p.val.integer)!;
					lookback = null;
				case 'c':
				case 's':
					// Print string or character
					Param p = stack_pop(&stack, &stack_len)!;

					if (*ptr == 'c'
						&& p.type != INTEGER) return EXPECTED_INTEGER~;
					if (*ptr == 's'
						&& p.type != STRING) return EXPECTED_STRING~;

					if (*ptr == 'c') fmt.printf("%c", p.val.integer)!;
					if (*ptr == 's') state.out(state.out_udata, p.val.str);
				case 'p':
					// Push i'th parameter
					int pidx = *++ptr - '0';

					if (pidx <= 0
						|| pidx > params.len) return INVALID_PARAMETER~;

					stack_push(&stack, &stack_len, params[pidx - 1])!;
					ptr++;
				case 'P':
				case 'g':
					if (!(*ptr).is_alpha()) return INVALID_PARAMETER~;

					char c = *ptr++;
					bool is_dyn = c.is_lower();

					if (op == 'P')
					{
						// Set dynamic or static variable
						Param p = stack_pop(&stack, &stack_len)!;

						if (is_dyn) dyn_vars[c - 'a'] = p;
						if (!is_dyn) state.static_vars[c - 'A'] = p;
					}
					else
					{
						// Get dynamic or static variable and push it to stack
						Param p;

						if (is_dyn) p = dyn_vars[c - 'a'];
						if (!is_dyn) p = state.static_vars[c - 'A'];

						stack_push(&stack, &stack_len, p)!;
					}
				case '\'':
					// Push char constant
					char c = *ptr++;

					if (*ptr++ != '\'') return UNEXPECTED_CHARACTER~;

					Param p = { .type = INTEGER, .val.integer = (long)c };

					stack_push(&stack, &stack_len, p)!;
				case '{':
					// Push integer constant
					String s;
					sz len = 0;

					while (ptr[len] != '\0')
					{
						if (ptr[len] == '}') break;
						len++;
					}

					s = (String)((++ptr)[:len - 1]);
					ptr += len;

					Param p = { .type = INTEGER, .val.integer = s.to_long()! };

					stack_push(&stack, &stack_len, p)!;
				case 'l':
					// Push length of popped string
					Param p = stack_pop(&stack, &stack_len)!;

					if (p.type != STRING) return EXPECTED_STRING~;

					Param pnew = {
						.type = INTEGER,
						.val.integer = p.val.str.len
					};
					stack_push(&stack, &stack_len, pnew)!;
				case '+':
				case '-':
				case '*':
				case '/':
				case 'm':
				case '&':
				case '|':
				case '^':
				case '=':
				case '>':
				case '<':
					if (op == '-' && colon) nextcase default;

					// Arithmetic and logic operations
					Param ap = stack_pop(&stack, &stack_len)!;
					Param bp = stack_pop(&stack, &stack_len)!;

					if (ap.type != INTEGER || bp.type != INTEGER)
					{
						return EXPECTED_INTEGER~;
					}

					long a = ap.val.integer;
					long b = bp.val.integer;

					Param r = { .type = INTEGER };

					switch (op)
					{
						case '+':
							r.val.integer = a + b;
						case '-':
							r.val.integer = a - b;
						case '*':
							r.val.integer = a * b;
						case '/':
							r.val.integer = a / b;
						case 'm':
							r.val.integer = a % b;
						case '&':
							r.val.integer = a & b;
						case '|':
							r.val.integer = a | b;
						case '^':
							r.val.integer = a ^ b;
						case '=':
							r.val.integer = (long)(a == b);
						case '>':
							r.val.integer = (long)(a > b);
						case '<':
							r.val.integer = (long)(a < b);
					}

					stack_push(&stack, &stack_len, r)!;
					ptr++;
				case 'A':
				case 'O':
					// Logical && and ||
					break;
				case '!':
				case '~':
					// Unary operators
					Param p = stack_pop(&stack, &stack_len)!;
					Param r = { .type = INTEGER };

					switch (op)
					{
						case '!':
							r.val.integer = (long)!((bool)r.val.integer);
						case '~':
							r.val.integer = ~r.val.integer;
					}
					stack_push(&stack, &stack_len, r)!;
				case 'i':
					// Add 1 to first two parameters
					$if params.len == 2:
						if (params.len < 2) return EXPECTED_PARAM~;
						if (params[0].type != INTEGER
							|| params[1].type != INTEGER)
						{
							return EXPECTED_INTEGER~;
						}

						params[0].val.integer++;
						params[1].val.integer++;
					$else
						return EXPECTED_PARAM~;
					$endif
				case '?':
					// Start of if statement condition
					if_depth++;
					ptr++;
				case 't':
					// End of if statement condition
					Param p = stack_pop(&stack, &stack_len)!;
					bool res = p.val.integer != 0;

					if_true = res;

					// Skip until %e or % if false;
					while (!res && *ptr != '\0')
					{
						if (*ptr++ == '%')
						{
							if (*ptr == 'e')
							{
								nextcase 'e';
							}
							else if (*ptr == ';')
							{
								nextcase ';';
							}
						}
					}

					if_depth--;
					ptr++;
				case 'e':
					// Start of else block
					if (if_true)
					{
						if_depth++;
						while (*ptr++ != '\0')
						{
							if (*ptr == '%' && ptr[1] == ';')
							{
								ptr++;
								nextcase ';';
							}
						}
					}
					ptr++;
				case ';':
					// End of if else chain
					if (if_depth <= 0) return NOT_IN_IF_STATEMENT~;
					ptr++;
					if_depth--;
					if_true = false;
				default:
					if (op == ':') colon = true;
					if (lookback == null) lookback = ptr - 1;
					lookback_len++;
					consumed = false;
					keep_going = true;
			}

			if (consumed)
			{
				lookback = null;
				lookback_len = 0;
				colon = false;
			}
		}
		else
		{
			state.out(state.out_udata, (String)(ptr++)[:1]);
		}
	}

	if (if_depth > 0) return IF_STATEMENT_INCOMPLETE~;
	if (lookback != null) return UNEXPECTED_CHARACTER~;
}
