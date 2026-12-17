"""Small executor for the Mozaic syntax used by the shipped preset scripts.

Executes source, not a second implementation of musical rules. UI/log/timer
registration are inert; MIDI output is recorded. Unknown commands fail loudly.
This does not emulate Mozaic scheduling or validate physical MIDI delivery.
"""
import collections
import math
import re


class Cells(collections.defaultdict):
    def __init__(self):
        super().__init__(float)

    def __getitem__(self, key):
        return super().__getitem__(int(key))

    def __setitem__(self, key, value):
        super().__setitem__(int(key), value)


class Mozaic:
    def __init__(self, source, globals=None):
        self.v = collections.defaultdict(float)
        self.a = collections.defaultdict(Cells)
        self.g = globals if globals is not None else Cells()
        self.output = []
        self.events = {}
        name = None
        for line in source.splitlines():
            line = line.split('//', 1)[0].strip()
            if not line:
                continue
            if line.lower() == '@end':
                name = None
            elif line.startswith('@'):
                name = line[1:].lower()
                self.events[name] = []
            elif name:
                self.events[name].append(line)

    def expr(self, expression):
        expression = expression.strip()
        # Mozaic's unary functions take one atom or a parenthesized expression.
        expression = re.sub(r'\bUnassigned\s+(\w+)',
                            lambda m: str(m[1].lower() not in self.v and m[1].lower() not in self.a), expression, flags=re.I)
        pattern = r'\b(Abs|Round|Sqrt|Floor|Ceil)\s+(\([^()]*\)|[\w]+(?:\[[^\[\]]*\])?)'
        while re.search(pattern, expression, re.I):
            expression = re.sub(pattern, lambda m: m[1].lower()+'('+m[2]+')', expression, flags=re.I)
        expression = expression.replace('<>', '!=')
        expression = re.sub(r'(?<![<>=!])=(?!=)', '==', expression)
        def token(m):
            word = m[0].lower()
            if word in ('and', 'or', 'not', 'abs', 'round', 'sqrt', 'floor', 'ceil', 'true', 'false'):
                return {'true': 'True', 'false': 'False'}.get(word, word)
            if word.startswith('global') and word[6:].isdigit():
                return 'self.g['+word[6:]+']'
            tail = expression[m.end():].lstrip()
            return ('self.a' if tail.startswith('[') else 'self.v')+'['+repr(word)+']'
        expression = re.sub(r'\b[A-Za-z_]\w*\b', token, expression)
        return eval(expression, {'__builtins__': {}, 'abs': abs, 'round': lambda x: math.floor(x+.5),
                                 'sqrt': math.sqrt, 'floor': math.floor, 'ceil': math.ceil}, {'self': self})

    def assign(self, target, value):
        target = target.strip().lower()
        match = re.fullmatch(r'(\w+)\[(.+)\]', target)
        if match:
            self.a[match[1]][self.expr(match[2])] = value
        elif target.startswith('global') and target[6:].isdigit():
            self.g[int(target[6:])] = value
        else:
            self.v[target] = value

    def call(self, name):
        lines = self.events[name.lower().lstrip('@')]
        self.run(lines, 0, len(lines))

    def run(self, lines, start, end):
        i = start
        while i < end:
            line = lines[i]
            lower = line.lower()
            if lower.startswith('if '):
                depth, j, branches = 1, i+1, [(i, line[3:])]
                while j < end:
                    s = lines[j].lower()
                    if s.startswith('if '): depth += 1
                    if s == 'endif': depth -= 1
                    if depth == 0: break
                    if depth == 1 and (s.startswith('elseif ') or s == 'else'):
                        branches.append((j, lines[j][7:] if s.startswith('elseif ') else None))
                    j += 1
                assert depth == 0, line
                branches.append((j, None))
                for n, (at, condition) in enumerate(branches[:-1]):
                    if condition is None or self.expr(condition):
                        if self.run(lines, at+1, branches[n+1][0]): return True
                        break
                i = j+1
                continue
            if lower.startswith('for '):
                match = re.fullmatch(r'for (\w+) = (.+) to (.+)', line, re.I)
                assert match, line
                depth, j = 1, i+1
                while j < end:
                    s = lines[j].lower()
                    if s.startswith('for '): depth += 1
                    if s == 'endfor': depth -= 1
                    if depth == 0: break
                    j += 1
                assert depth == 0, line
                for value in range(int(self.expr(match[2])), int(self.expr(match[3]))+1):
                    self.assign(match[1], value)
                    if self.run(lines, i+1, j): return True
                i = j+1
                continue
            if lower == 'exit': return True
            if lower.startswith('call '): self.call(line[5:])
            elif lower == 'sendmidithru':
                self.output.append(('thru', self.v['midibyte1'], self.v['midibyte2'], self.v['midibyte3']))
            elif lower.startswith('fillarray '):
                name, value, count = [x.strip() for x in line[10:].split(',')]
                for index in range(int(self.expr(count))): self.a[name.lower()][index] = self.expr(value)
            elif lower.startswith('copyarray '):
                args = [x.strip() for x in line[10:].split(',')]
                source, destination, count = args
                offset, dest_offset = "0", "0"
                values = [self.a[source.lower()][self.expr(offset)+n] for n in range(int(self.expr(count)))]
                for n, value in enumerate(values): self.a[destination.lower()][self.expr(dest_offset)+n] = value
            elif re.match(r'^\w+(\[.+\])? = ', line):
                target, expression = line.split(' = ', 1)
                if expression.startswith('['):
                    for n, value in enumerate(expression[1:-1].split(',')): self.a[target.lower()][n] = self.expr(value)
                else: self.assign(target, self.expr(expression))
            elif lower.startswith(('sendmidicc ', 'sendmidinoteon ', 'sendmidinoteoff ', 'sendmidipitchbend ')):
                command, args = line.split(' ', 1)
                self.output.append((command.lower(), *(self.expr(x) for x in args.split(','))))
            elif lower.startswith('sendsysex '):
                name, count = line.split(' ', 1)[1].split(',')
                self.output.append(('sysex', *(self.a[name.strip().lower()][n] for n in range(int(self.expr(count))))))
            elif lower.startswith(('log ', 'settimerinterval ', 'starttimer', 'setshortname ', 'showlayout ', 'labelpad ')):
                pass
            else: raise ValueError('Unsupported Mozaic command: '+line)
            i += 1
        return False

    def midi(self, command, channel, data1, data2=0):
        self.v.update(midicommand=command, midichannel=channel, midibyte1=command+channel, midibyte2=data1, midibyte3=data2)
        self.call('OnMidiInput')
