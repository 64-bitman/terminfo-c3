module terminfo;

import std::collections::deque;
import std::core::string;
import std::io;

excuse
{
	UNEXPECTED_CHARACTER,
	TOO_MANY_PARAMETERS,
	EXPECTED_PARAM,
	EXPECTED_INTEGER,
	EXPECTED_STRING,
	INVALID_PARAMETER,
	INVALID_PARAMETER_VALUE,
	INVALID_VAR_NAME,
	INVALID_PADDING,
	DIVISION_BY_ZERO,
	NOT_IN_IF_STATEMENT,
	IF_STATEMENT_INCOMPLETE,
	STACK_FULL
}

<*
 Should append "str" somewhere
*>
alias TerminfoExpandOutFn = fn void(void* udata, String str);

<*
 "n": The delay in milliseconds
 "force": If padding is mandatory ('/' flag)
 "scale": If padding should scale with number of lines ('*' flag)
*>
alias TerminfoExpandPadFn = fn void(
	void* udata,
	double n,
	bool force,
	bool scale
);

const STACK_SIZE @local = 128;

struct TerminfoState
{
	Param[26] static_vars;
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

fn void TerminfoState.init(&self)
{
	mem::set(&self.static_vars, 0, self.static_vars.len * Param::size);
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
 Returns the position just after the matching %; (or %e, if stop_at_else)
*>
fn char*? skip_branch(char* ptr, bool stop_at_else) @local @inline
{
	int depth = 0;

	while (*ptr != '\0')
	{
		if (*ptr++ != '%') continue;

		switch (*ptr)
		{
			case '\0':
				return IF_STATEMENT_INCOMPLETE~;
			case '?':
				depth++;
			case ';':
				if (depth == 0) return ptr + 1;
				depth--;
			case 'e':
				if (depth == 0 && stop_at_else) return ptr + 1;
		}
		ptr++; // consume the op, so %% is handled correctly
	}
	return IF_STATEMENT_INCOMPLETE~;
}

<*
 Expand the capability string if it has any parameters in it. Up to 9
 parameters are supported. Note that "str" must not contain any internal NUL
 bytes.

 @param state : "State to use, which will hold static variables"
 @param str : "Capability string"
 @param out : "Output function to use"
 @param out_udata : "User data for output function"
 @param param_vals : "Parameters, may only be String, char, or numeric types"
 @param pad : "Function to call for padding (man 5 terminfo)"
 @param pad_udata : "User data for pad function"

 @require state != null
 @require out != null
 @require param_vals.len <= 9
*>
fn void? expand(
	TerminfoState* state,
	String str,
	TerminfoExpandOutFn out,
	void* out_udata,
	param_vals...,
	TerminfoExpandPadFn pad = null,
	void* pad_udata = null
)
{
	if (param_vals.len > 9) return TOO_MANY_PARAMETERS~;
	if (str.len == 0) return;

	Param[9] param_buf;
	Param[] params;

	foreach (idx, any param : param_vals)
	{
		if (param.type.kind.is_int())
		{
			param_buf[idx].type = INTEGER;
			param_buf[idx].val.integer = types::any_to_int(param, long)!;
		}
		else if (param.type == String::typeid)
		{
			param_buf[idx].type = STRING;
			param_buf[idx].val.str = param.as(String);
		}
		else
		{
			return INVALID_PARAMETER_VALUE~;
		}
		params = param_buf[:idx + 1];
	}

	if (str.len == 0) return;

	Param[26] dyn_vars;
	Param[STACK_SIZE] stack; // Parameter stack
	sz stack_len = 0;

	char[32] buf;

	Formatter fmt;
	char* ptr     = &str[0];
	void*[] udata = { out, out_udata };

	fmt.init(fn (udata, c)
	{
		void** arr              = udata;
		TerminfoExpandOutFn out = arr[0];
		void* out_udata         = arr[1];
		out(out_udata, (String)(&c)[:1]);
	}, udata.ptr);

	char* lookback  = null;
	sz lookback_len = 0;

	// Used to differentiate %- from %- flag in integer format
	bool colon      = false;
	int if_depth    = 0; // %?
	int then_depth;   // %t
	bool if_true    = false;
	bool keep_going = false;

	while (*ptr != '\0')
	{
		bool consumed  = true;
		bool op_prefix = *ptr == '%';

		if (pad != null && *ptr == '$' && ptr[1] == '<')
		{
			// Handle padding/delay
			ptr += 2;

			String s;
			sz len       = 0;
			bool got_dot = false;

			while (ptr[len] != '\0')
			{
				if (ptr[len] == '.' && !got_dot)
				{
					got_dot = true;
				}
				else if (!ptr[len].is_digit())
				{
					break;
				}
				len++;
			}

			s = (String)((ptr)[:len]);
			ptr += len;

			bool force = false;
			bool scale = false;

			while (*ptr == '*' || *ptr == '/')
			{
				char flag = *ptr++;

				if (flag == '*') scale = true;
				if (flag == '/') force = true;
			}
			if (*ptr != '>') return INVALID_PADDING~;

			double delay = s.to_double() ?? INVALID_PADDING~!;

			pad(pad_udata, delay, force, scale);

			ptr++;
			continue;
		}

		if (op_prefix || keep_going)
		{
			char op = *++ptr;

			switch (op)
			{
				case '%':
					out(out_udata, "%");
					ptr++;
				case 'd':
				case 'o':
				case 'x':
				case 'X':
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
					if (*ptr == 's') out(out_udata, p.val.str);
					ptr++;
				case 'p':
					// Push i'th parameter
					int pidx = *++ptr - '0';

					if (pidx <= 0
						|| pidx > params.len) return INVALID_PARAMETER~;

					stack_push(&stack, &stack_len, params[pidx - 1])!;
					ptr++;
				case 'P':
				case 'g':
					char c = *++ptr;

					if (!(*ptr).is_alpha()) return INVALID_PARAMETER~;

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
					ptr++;
				case '\'':
					// Push char constant
					ptr++;

					char c = *ptr;

					if (*++ptr != '\'') return UNEXPECTED_CHARACTER~;

					Param p = { .type = INTEGER, .val.integer = (long)c };

					stack_push(&stack, &stack_len, p)!;
					ptr++;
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
					ptr++;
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
				case 'A':
				case 'O':
					if ((op == '-' || op == '+') && colon) nextcase default;

					// Arithmetic and logic operations
					Param bp = stack_pop(&stack, &stack_len)!;
					Param ap = stack_pop(&stack, &stack_len)!;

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
							if (b == 0) return DIVISION_BY_ZERO~;
							r.val.integer = a / b;
						case 'm':
							if (b == 0) return DIVISION_BY_ZERO~;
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
						case 'A':
							r.val.integer = (long)(a != 0 && b != 0);
						case 'O':
							r.val.integer = (long)(a != 0 || b != 0);
					}

					stack_push(&stack, &stack_len, r)!;
					ptr++;
				case '!':
				case '~':
					// Unary operators
					Param p = stack_pop(&stack, &stack_len)!;
					Param r = { .type = INTEGER };

					switch (op)
					{
						case '!':
							r.val.integer = (long)!((bool)p.val.integer);
						case '~':
							r.val.integer = ~p.val.integer;
					}
					stack_push(&stack, &stack_len, r)!;
					ptr++;
				case 'i':
					// Add 1 to first two parameters
					if (params.len < 2) return EXPECTED_PARAM~;
					if (params[0].type != INTEGER || params[1].type != INTEGER)
					{
						return EXPECTED_INTEGER~;
					}

					params[0].val.integer++;
					params[1].val.integer++;
					ptr++;
				case '?':
					// start of if statement
					if_depth++;
					ptr++;
				case 't':
					// End of if statement condition
					if (if_depth <= 0) return NOT_IN_IF_STATEMENT~;

					Param p = stack_pop(&stack, &stack_len)!;
					if (p.type != INTEGER) return EXPECTED_INTEGER~;
					ptr++;

					if (p.val.integer == 0)
					{
						ptr = skip_branch(ptr, true)!;
						if (ptr[-1] == ';') if_depth--; // there was no else
					}
				case 'e':
					// else
					if (if_depth <= 0) return NOT_IN_IF_STATEMENT~;
					ptr = skip_branch(ptr + 1, false)!;
					if_depth--;
				case ';':
					// end of current if statement
					if (if_depth <= 0) return NOT_IN_IF_STATEMENT~;
					if_depth--;
					ptr++;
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
				keep_going = false;
			}
		}
		else
		{
			out(out_udata, (String)(ptr++)[:1]);
		}
	}

	if (if_depth > 0) return IF_STATEMENT_INCOMPLETE~;
	if (lookback != null) return UNEXPECTED_CHARACTER~;
}

<*
 Helper function for expand() that returns a string. This will use the temp
 allocator implicitly.
*>
fn String? expand_to_str(
	Allocator allocator,
	TerminfoState* state,
	String str,
	param_vals...,
	TerminfoExpandPadFn pad = null,
	void* pad_udata = null
) => @pool()
{
	DString builder;
	builder.tinit(capacity: str.len);

	expand(state, str, fn (udata, s)
	{
		DString* builder = udata;
		builder.append_string(s);
	}, &builder, ...param_vals, pad: pad, pad_udata: pad_udata)!;

	return builder.copy_str(allocator);
}
