{ The query language: a text about classes and properties, in the manner of Hibernate's HQL.

    from TBook b where b.Author.Name = :name and (b.Pages > 100 or b.Title like 'Il %') order by b.Title
    select distinct a from TAuthor a join a.Books b where b.Pages > 100
    select a.Name, count(b), max(b.Pages) as longest from TAuthor a left join a.Books b group by a.Name having count(b) > 0
    select a, count(b) from TAuthor a join TBook b on b.Author = a group by a
    update TBook b set b.Pages = b.Pages + 1, b.Title = :title where b.Author.Name = 'Calvino'
    delete from TBook b where b.Pages = 0
    select a.Name from TAuthor a union select b.Title from TBook b order by 1

  This unit only reads the text and builds its tree (HqlParse): it knows nothing of classes,
  tables or databases. Whoever translates the tree into SQL is the DAO (pasbernate.core), which
  knows the mapping. A text that does not hold is an EOrmMapping with the fault 'hql-syntax' and
  the column (from 1) where the reading stopped.

  The words of the language are in English and case-insensitive. }
unit pasbernate.hql;

interface

uses
  SysUtils, Generics.Collections, pasbernate.faults;

type
  THqlNodeKind = (
    { values }
    hnPath, hnInteger, hnFloat, hnText, hnBoolean, hnNull, hnParam, hnFunction, hnAggregate, hnNegate, hnArithmetic,
    hnConcat, hnCase, hnSubquery, hnQuantified, hnElements, hnTuple,
    { conditions }
    hnCompare, hnLike, hnIn, hnBetween, hnIsNull, hnIsTrue, hnIsEmpty, hnAnd, hnOr, hnNot, hnExists, hnMember,
    hnDistinctFrom);

  { Where the rows with no value go in an "order by": as the database does, or as it was written. }
  THqlNulls = (hoNullsAsDatabase, hoNullsFirst, hoNullsLast);

  THqlStatement = class;

  { A node of the tree. Which fields count depends on the kind:
    hnPath        Names (b, Author, Name)
    hnInteger     IntValue          hnFloat  FloatValue      hnText  Text
    hnBoolean     IntValue (0, 1)   hnParam  Text (the name, lowercase)
    hnFunction    Text (the name, lowercase), Children (the arguments). What has a syntax of its own takes a
                  name with a space, one for each form: "trim leading" (and trailing, both), "pad leading",
                  "pad trailing", "cast text" (integer, float, date, time, datetime: also what str(x) and
                  extract(date from x) become), "local date" (time, datetime); extract(year from x) is year(x)
    hnAggregate   Text (count, sum, min, max, avg), Children[0] (none for count of all), Distinct
    hnNegate      Text (+ -), Children[0]
    hnArithmetic  Text (+ - * / %), Children[0], Children[1]
    hnConcat      Children[0], Children[1] (two texts joined: ||)
    hnCase        IntValue (1: "case x when …", and x is Children[0]; 0: "case when …"), then for each "when"
                  two children, what it looks for (a value, or a condition) and what it gives; one more at
                  the end if there is an "else"
    hnCompare     Text (= <> < <= > >=), Children[0], Children[1]
    hnLike        Text (like, ilike), Children[0], Children[1], Children[2] if there is an "escape", Negated
    hnSubquery    Sub (a query between parentheses, used as a value)
    hnQuantified  Sub, Text (all, any): every row or some row of the query, at the right of a comparison; with
                  no Sub, Children[0] is the path of a list: all(elements(a.Books))
    hnElements    Text (max, min), Children[0] (the path of a list): max(elements(a.Books))
    hnTuple       Children, two or more values between parentheses: (b.Title, b.Pages)
    hnExists      Sub
    hnIn          Children[0] and then the values of the list (none, or one hnSubquery), Negated; an hnParam
                  among them can be a list of values, known only when the query is run
    hnBetween     Children[0], Children[1] (low), Children[2] (high), Negated
    hnIsNull      Children[0], Negated
    hnIsTrue      Children[0], IntValue (1: is true, 0: is false), Negated
    hnIsEmpty     Children[0] (the path of a list), Negated
    hnDistinctFrom  Children[0], Children[1]: two values, or NULL and a value; Negated: "is not distinct from"
    hnMember      Children[0] (an object or its key), Children[1] (the path of a list), Negated
    hnAnd, hnOr   Children[0], Children[1]       hnNot  Children[0] }
  THqlNode = class
  public
    Kind: THqlNodeKind;
    { where it starts in the text, from 0 }
    Position: Int;
    Text: string;
    Names: TList<String>;
    IntValue: Int64;
    FloatValue: Float64;
    Negated: Boolean;
    Distinct: Boolean;
    Children: TList<THqlNode>;
    Sub: THqlStatement;
    constructor Create(NodeKind: THqlNodeKind; At: Int);
    { True for the kinds that are a condition (true or false), not a value. }
    function IsCondition: Boolean;
  end;

  THqlOrder = class
  public
    Value: THqlNode;
    Descending: Boolean;
    Nulls: THqlNulls;
  end;

  { One thing selected: a value and its name, with or without "as" (lowercase; '' if none). }
  THqlSelected = class
  public
    Value: THqlNode;
    Name: string;
  end;

  { What is put beside the class of the query: a join, "[inner | left [outer] | right [outer]] join [fetch] path
    [[as] alias] [with | on condition]"; or one more class, "cross join Class [[as] alias]" and
    ", Class [[as] alias]". }
  THqlJoin = class
  public
    Position: Int;
    { the linked object or the list to join: b.Author, a.Books; or a single name, that of a class (always
      with IsCross and IsRoot; in the others whoever knows the classes tells it from a link) }
    Path: THqlNode;
    { lowercase; '' if none }
    Alias: string;
    AliasPosition: Int;
    { inner: a row with nothing to join is dropped; otherwise (left) it stays }
    Inner: Boolean;
    { right: what is joined stays, even with nothing before it to go with }
    IsRight: Boolean;
    { every row with every row: "cross join", and a class after a comma }
    IsCross, IsRoot: Boolean;
    { the linked object is read too, into the property of its owner }
    Fetch: Boolean;
    { one more condition for the join; nil if none }
    Extra: THqlNode;
  end;

  { What a statement does: it reads, or it changes rows without reading them. }
  THqlAction = (haSelect, haUpdate, haDelete);

  { One "property = value" of an "update". }
  THqlAssignment = class
  public
    Path: THqlNode;
    { an hnNull for "= null" }
    Value: THqlNode;
  end;

  { Several queries put together have Members and Operators, and Orders, Limit and Offset for the whole;
    the class is that of the first of them.

    A query, read. An "update" has the class, the alias, Assignments and Where; a "delete" the class, the
    alias and Where. }
  THqlStatement = class
  public
    Source: string;
    Action: THqlAction;
    { "update versioned": the version of the rows goes up }
    Versioned: Boolean;
    Assignments: TList<THqlAssignment>;
    { what comes after "select" (empty if there is no select), and whether "distinct" was written }
    Selected: TList<THqlSelected>;
    Distinct: Boolean;
    { "group by" and "having": empty, nil if they are not there }
    Groups: TList<THqlNode>;
    Having: THqlNode;
    Joins: TList<THqlJoin>;
    { the class after "from", as written, and where; the alias in lowercase ('' if none) }
    EntityName, Alias: string;
    ClassPosition: Int;
    { nil if there is no "where" }
    Where: THqlNode;
    Orders: TList<THqlOrder>;
    { the queries of a "union", an "intersect", an "except" (empty: this is one query), and what is between
      them, one less: "union", "union all", "intersect", "except". Done from left to right }
    Members: TList<THqlStatement>;
    Operators: TList<String>;
    { in a subquery, "from a.Books b": the path of the link (EntityName is ''); nil if a class is named }
    SourcePath: THqlNode;
    { "limit" (or "fetch first … rows only") and "offset": an hnInteger or an hnParam; nil if they are not there }
    Limit, Offset: THqlNode;
    { the names of the parameters, lowercase, each once, in order of appearance; a subquery shares
      the list of the query it is in }
    Params: TList<String>;
    { for whoever translates it: the state of the mappings it was last found right for (0: never).
      The only thing written after the reading, and writing it twice does no harm. }
    CheckedFor: Int;
  end;

{ Reads a query. Raises EOrmMapping ('hql-syntax': column, what was expected, what was found). }
function HqlParse(const Source: string): THqlStatement;

implementation

type
  THqlTokenKind = (htWord, htInteger, htFloat, htText, htParam, htSymbol, htEnd);

  THqlToken = class
  public
    Kind: THqlTokenKind;
    Position: Int;
    { a word as written; a symbol; the text of a literal without its quotes; the name of a parameter }
    Text: string;
    { a word in lowercase }
    Lower: string;
    IntValue: Int64;
    FloatValue: Float64;
  end;

  THqlParser = class
  private
    FSource: string;
    FTokens: TList<THqlToken>;
    FNext: Int;
    { the parameters of the whole text }
    FParams: TList<String>;
    { reading a "select" with its "from" still to come }
    FLeading: Boolean;
    procedure Tokenize;
    function Peek: THqlToken;
    function Take: THqlToken;
    function IsWord(const Word: string): Boolean;
    function IsWordAfter(const Word: string): Boolean;
    function IsSymbol(const Symbol: string): Boolean;
    function IsSymbolAfter(const Symbol: string): Boolean;
    function AcceptWord(const Word: string): Boolean;
    function AcceptSymbol(const Symbol: string): Boolean;
    procedure NeedWord(const Word: string);
    procedure NeedSymbol(const Symbol: string);
    function Stopped(const Expected: string): EOrmMapping;
    function StoppedAt(At: Int; const Expected, Found: string): EOrmMapping;
    function Shown(Token: THqlToken): string;
    function IsReserved(const Lower: string): Boolean;
    function Pair(NodeKind: THqlNodeKind; At: Int; Left, Right: THqlNode): THqlNode;
    function ParseOr: THqlNode;
    function ParseAnd: THqlNode;
    function ParseNot: THqlNode;
    function ParseComparison: THqlNode;
    function ParseValue: THqlNode;
    function ParseSum: THqlNode;
    function ParseProduct: THqlNode;
    function ParseUnary: THqlNode;
    function ParsePrimary: THqlNode;
    function ParseCase(At: Int): THqlNode;
    function ParseCall(Name: THqlToken): THqlNode;
    function ParseTrim(Name: THqlToken): THqlNode;
    function ParseCharacter: THqlNode;
    function StartsCase: Boolean;
    function OneOf(const Names: array of string): string;
    function NewStatement: THqlStatement;
    procedure ParseTarget(Into: THqlStatement);
    function ParseUpdate: THqlStatement;
    function ParseDelete: THqlStatement;
    function ParseQuery(Nested: Boolean): THqlStatement;
    function ParseWhole(Nested: Boolean): THqlStatement;
    function ParseMember(Nested: Boolean): THqlStatement;
    procedure ParseOrder(Into: THqlStatement);
    function StartsSet: Boolean;
    function QueryAt(Index: Int): Boolean;
    procedure ParseSelect(Into: THqlStatement);
    function StartsLimit: Boolean;
    function StartsAlias: Boolean;
    function StartsJoinCondition: Boolean;
    function StartsCross: Boolean;
    function ParseJoin(Nested: Boolean): THqlJoin;
    function ParseRowNumber: THqlNode;
    function StartsQuery: Boolean;
    function ParseSubquery(NodeKind: THqlNodeKind; At: Int): THqlNode;
  public
    function Parse(const Source: string): THqlStatement;
  end;

constructor THqlNode.Create(NodeKind: THqlNodeKind; At: Int);
begin
  Kind := NodeKind;
  Position := At;
  Text := '';
  Names := TList<String>.Create();
  IntValue := 0;
  FloatValue := 0;
  Negated := False;
  Distinct := False;
  Children := TList<THqlNode>.Create();
  Sub := nil;
end;

function THqlNode.IsCondition: Boolean;
begin
  Result := (Kind = hnCompare) or (Kind = hnLike) or (Kind = hnIn) or (Kind = hnBetween) or (Kind = hnIsNull)
    or (Kind = hnIsTrue) or (Kind = hnIsEmpty) or (Kind = hnAnd) or (Kind = hnOr) or (Kind = hnNot) or (Kind = hnExists) or (Kind = hnMember)
    or (Kind = hnDistinctFrom);
end;

function IsLetter(Sign: Byte): Boolean;
begin
  Result := ((Sign >= 'a') and (Sign <= 'z')) or ((Sign >= 'A') and (Sign <= 'Z')) or (Sign = '_');
end;

function IsDigit(Sign: Byte): Boolean;
begin
  Result := (Sign >= '0') and (Sign <= '9');
end;

function THqlParser.StoppedAt(At: Int; const Expected, Found: string): EOrmMapping;
begin
  Result := OrmFault('hql-syntax', [IntToStr(At + 1), Expected, Found]);
end;

function THqlParser.Shown(Token: THqlToken): string;
begin
  case Token.Kind of
    htEnd: Result := OrmFaultText('hql-word-end', ['']);
    htParam: Result := '«:' + Token.Text + '»';
    htText: Result := OrmFaultText('hql-word-text', ['']);
  else
    Result := '«' + Token.Text + '»';
  end;
end;

function THqlParser.Stopped(const Expected: string): EOrmMapping;
begin
  Result := StoppedAt(Peek().Position, Expected, Shown(Peek()));
end;

procedure THqlParser.Tokenize;
var
  Index, Start: Int;
  Token: THqlToken;
  Sign: Byte;
  Scale: Float64;
  Two: string;

  procedure Add(TokenKind: THqlTokenKind; const Text: string);
  begin
    Token := THqlToken.Create();
    Token.Kind := TokenKind;
    Token.Position := Start;
    Token.Text := Text;
    Token.Lower := LowerCase(Text);
    Token.IntValue := 0;
    Token.FloatValue := 0;
    FTokens.Add(Token);
  end;

begin
  FTokens := TList<THqlToken>.Create();
  Index := 0;
  while Index < Length(FSource) do
  begin
    Sign := FSource[Index];
    if (Sign = ' ') or (Sign = #9) or (Sign = #10) or (Sign = #13) then
    begin
      Index := Index + 1;
      Continue;
    end;
    Start := Index;
    if Copy(FSource, Index, 2) = '/*' then
    begin
      (* a comment: it ends at the first closing sign, and counts as a space *)
      Index := Index + 2;
      while (Index < Length(FSource)) and (Copy(FSource, Index, 2) <> '*/') do
        Index := Index + 1;
      if Index >= Length(FSource) then
        raise StoppedAt(Start, OrmFaultText('hql-word-comment', ['']), OrmFaultText('hql-word-end', ['']));
      Index := Index + 2;
      Continue;
    end;
    if IsLetter(Sign) then
    begin
      while (Index < Length(FSource)) and (IsLetter(FSource[Index]) or IsDigit(FSource[Index])) do
        Index := Index + 1;
      Add(htWord, Copy(FSource, Start, Index - Start));
    end
    else if IsDigit(Sign) then
    begin
      while (Index < Length(FSource)) and IsDigit(FSource[Index]) do
        Index := Index + 1;
      if (Index + 1 < Length(FSource)) and (FSource[Index] = '.') and IsDigit(FSource[Index + 1]) then
      begin
        Add(htFloat, '');
        Index := Start;
        while IsDigit(FSource[Index]) do
        begin
          Token.FloatValue := Token.FloatValue * 10 + (Ord(FSource[Index]) - Ord('0'));
          Index := Index + 1;
        end;
        Index := Index + 1;
        Scale := 1;
        while (Index < Length(FSource)) and IsDigit(FSource[Index]) do
        begin
          Scale := Scale / 10;
          Token.FloatValue := Token.FloatValue + (Ord(FSource[Index]) - Ord('0')) * Scale;
          Index := Index + 1;
        end;
        Token.Text := Copy(FSource, Start, Index - Start);
      end
      else
      begin
        if Index - Start > 18 then
          raise StoppedAt(Start, OrmFaultText('hql-word-number', ['']), '«' + Copy(FSource, Start, Index - Start) + '»');
        Add(htInteger, Copy(FSource, Start, Index - Start));
        Token.IntValue := StrToInt64(Token.Text);
      end;
    end
    else if Sign = '''' then
    begin
      (* a text between quotes; a quote inside it is written twice *)
      Add(htText, '');
      Index := Index + 1;
      while True do
      begin
        if Index >= Length(FSource) then
          raise StoppedAt(Start, OrmFaultText('hql-word-quote', ['']), OrmFaultText('hql-word-end', ['']));
        if FSource[Index] = '''' then
        begin
          if (Index + 1 < Length(FSource)) and (FSource[Index + 1] = '''') then
          begin
            Token.Text := Token.Text + '''';
            Index := Index + 2;
            Continue;
          end;
          Index := Index + 1;
          Break;
        end;
        Token.Text := Token.Text + Copy(FSource, Index, 1);
        Index := Index + 1;
      end;
    end
    else if Sign = ':' then
    begin
      Index := Index + 1;
      if (Index >= Length(FSource)) or not IsLetter(FSource[Index]) then
        raise StoppedAt(Start, OrmFaultText('hql-word-param', ['']), '«:»');
      while (Index < Length(FSource)) and (IsLetter(FSource[Index]) or IsDigit(FSource[Index])) do
        Index := Index + 1;
      Add(htParam, Copy(FSource, Start + 1, Index - Start - 1));
    end
    else
    begin
      Two := Copy(FSource, Index, 2);
      if (Two = '<>') or (Two = '!=') or (Two = '<=') or (Two = '>=') or (Two = '||') then
      begin
        Add(htSymbol, Two);
        Index := Index + 2;
      end
      else if (Sign = '(') or (Sign = ')') or (Sign = ',') or (Sign = '.') or (Sign = '=') or (Sign = '<') or (Sign = '>')
        or (Sign = '+') or (Sign = '-') or (Sign = '*') or (Sign = '/') or (Sign = '%') then
      begin
        Add(htSymbol, Copy(FSource, Index, 1));
        Index := Index + 1;
      end
      else
        raise StoppedAt(Index, OrmFaultText('hql-word-query', ['']), '«' + Copy(FSource, Index, 1) + '»');
    end;
  end;
  Start := Length(FSource);
  Add(htEnd, '');
end;

function THqlParser.Peek: THqlToken;
begin
  Result := FTokens[FNext];
end;

function THqlParser.Take: THqlToken;
begin
  Result := FTokens[FNext];
  if Result.Kind <> htEnd then
    FNext := FNext + 1;
end;

function THqlParser.IsWord(const Word: string): Boolean;
begin
  Result := (Peek().Kind = htWord) and (Peek().Lower = Word);
end;

function THqlParser.IsWordAfter(const Word: string): Boolean;
begin
  Result := (FNext + 1 < FTokens.Count) and (FTokens[FNext + 1].Kind = htWord) and (FTokens[FNext + 1].Lower = Word);
end;

function THqlParser.IsSymbolAfter(const Symbol: string): Boolean;
begin
  Result := (FNext + 1 < FTokens.Count) and (FTokens[FNext + 1].Kind = htSymbol) and (FTokens[FNext + 1].Text = Symbol);
end;

function THqlParser.IsSymbol(const Symbol: string): Boolean;
begin
  Result := (Peek().Kind = htSymbol) and (Peek().Text = Symbol);
end;

function THqlParser.AcceptWord(const Word: string): Boolean;
begin
  Result := IsWord(Word);
  if Result then
    FNext := FNext + 1;
end;

function THqlParser.AcceptSymbol(const Symbol: string): Boolean;
begin
  Result := IsSymbol(Symbol);
  if Result then
    FNext := FNext + 1;
end;

procedure THqlParser.NeedWord(const Word: string);
begin
  if not AcceptWord(Word) then
    raise Stopped('«' + Word + '»');
end;

procedure THqlParser.NeedSymbol(const Symbol: string);
begin
  if not AcceptSymbol(Symbol) then
    raise Stopped('«' + Symbol + '»');
end;

{ The words that cannot be an alias: after the class, one of these starts the next part. The words of
  the language that came later (on, limit, offset, nulls, escape, ilike) are not among them: they are
  told from a name by what follows (StartsLimit, StartsJoinCondition) or by where they are. }
function THqlParser.IsReserved(const Lower: string): Boolean;
begin
  Result := (Lower = 'where') or (Lower = 'order') or (Lower = 'group') or (Lower = 'having') or (Lower = 'join')
    or (Lower = 'inner') or (Lower = 'left') or (Lower = 'right') or (Lower = 'full') or (Lower = 'fetch')
    or (Lower = 'with') or (Lower = 'as') or (Lower = 'from') or (Lower = 'select') or (Lower = 'and') or (Lower = 'or')
    or (Lower = 'not');
end;

{ "limit" and "offset" are the clause when a number or a parameter follows, which an alias never has. }
function THqlParser.StartsLimit: Boolean;
begin
  Result := (IsWord('limit') or IsWord('offset')) and (FNext + 1 < FTokens.Count)
    and ((FTokens[FNext + 1].Kind = htInteger) or (FTokens[FNext + 1].Kind = htParam));
end;

{ A name given with no "as". }
function THqlParser.StartsAlias: Boolean;
begin
  Result := (Peek().Kind = htWord) and not IsReserved(Peek().Lower) and not StartsLimit() and not StartsCross()
    and not StartsSet();
end;

{ "union", "intersect" and "except" are names like any other, unless a query follows. }
function THqlParser.StartsSet: Boolean;
var
  After: THqlToken;
begin
  Result := False;
  if FLeading or not (IsWord('union') or IsWord('intersect') or IsWord('except')) then
    Exit;
  After := FTokens[FNext + 1];
  if After.Kind = htWord then
    Result := (After.Lower = 'all') or (After.Lower = 'select') or (After.Lower = 'from')
  else
    Result := (After.Kind = htSymbol) and (After.Text = '(');
end;

{ "cross" is a name like any other, unless "join" follows. }
function THqlParser.StartsCross: Boolean;
begin
  Result := IsWord('cross') and IsWordAfter('join');
end;

{ "on" after the path of a join: it opens the condition, unless what follows cannot be the start of one
  ("join b.Author on where on.Rating > 4": there it is the alias). }
function THqlParser.StartsJoinCondition: Boolean;
var
  After: THqlToken;
begin
  Result := False;
  if not IsWord('on') then
    Exit;
  After := FTokens[FNext + 1];
  case After.Kind of
    htEnd: Result := False;
    htSymbol: Result := (After.Text = '(') or (After.Text = '-') or (After.Text = '+');
    htWord:
      begin
        Result := not IsReserved(After.Lower) or (After.Lower = 'not');
        { "on on a.Rating > 4": the alias, then the condition; "on on.Rating > 4": the condition }
        if (After.Lower = 'on') and (FNext + 2 < FTokens.Count) and (FTokens[FNext + 2].Text <> '.') then
          Result := False;
        { "on limit 10": the alias, then the clause }
        if ((After.Lower = 'limit') or (After.Lower = 'offset')) and (FNext + 2 < FTokens.Count)
            and ((FTokens[FNext + 2].Kind = htInteger) or (FTokens[FNext + 2].Kind = htParam)) then
          Result := False;
      end;
  else
    Result := True;
  end;
end;

function THqlParser.Pair(NodeKind: THqlNodeKind; At: Int; Left, Right: THqlNode): THqlNode;
begin
  Result := THqlNode.Create(NodeKind, At);
  Result.Children.Add(Left);
  Result.Children.Add(Right);
end;

function THqlParser.ParseOr: THqlNode;
var
  At: Int;
begin
  Result := ParseAnd();
  while IsWord('or') do
  begin
    At := Take().Position;
    Result := Pair(hnOr, At, Result, ParseAnd());
  end;
end;

function THqlParser.ParseAnd: THqlNode;
var
  At: Int;
begin
  Result := ParseNot();
  while IsWord('and') do
  begin
    At := Take().Position;
    Result := Pair(hnAnd, At, Result, ParseNot());
  end;
end;

function THqlParser.ParseNot: THqlNode;
var
  At: Int;
begin
  if IsWord('not') then
  begin
    At := Take().Position;
    Result := THqlNode.Create(hnNot, At);
    Result.Children.Add(ParseNot());
    Exit;
  end;
  Result := ParseComparison();
end;

function THqlParser.ParseComparison: THqlNode;
var
  Left, Right: THqlNode;
  Quantifier: THqlToken;
  At: Int;
  Symbol: string;
  Negated: Boolean;
begin
  Left := ParseValue();
  Result := Left;
  At := Peek().Position;
  if Peek().Kind = htSymbol then
  begin
    Symbol := Peek().Text;
    if (Symbol = '=') or (Symbol = '<>') or (Symbol = '!=') or (Symbol = '<') or (Symbol = '<=') or (Symbol = '>')
      or (Symbol = '>=') then
    begin
      Take();
      if (IsWord('all') or IsWord('every') or IsWord('any') or IsWord('some')) and IsSymbolAfter('(') then
      begin
        { x > all (select …): the comparison holds for every row of the query, or for some }
        Quantifier := Take();
        Take();
        if IsWord('elements') and IsSymbolAfter('(') then
        begin
          { x > all(elements(a.Books)): every item of the list, by its key }
          Take();
          Take();
          Right := THqlNode.Create(hnQuantified, Quantifier.Position);
          Right.Children.Add(ParseValue());
          NeedSymbol(')');
        end
        else
        begin
          if not StartsQuery() then
            raise Stopped(OrmFaultText('hql-word-sub', ['']));
          Right := ParseSubquery(hnQuantified, Quantifier.Position);
        end;
        if (Quantifier.Lower = 'all') or (Quantifier.Lower = 'every') then
          Right.Text := 'all'
        else
          Right.Text := 'any';
        NeedSymbol(')');
        Result := Pair(hnCompare, At, Left, Right);
      end
      else
        Result := Pair(hnCompare, At, Left, ParseValue());
      if Symbol = '!=' then
        Symbol := '<>';
      Result.Text := Symbol;
    end;
    Exit;
  end;
  if IsWord('is') then
  begin
    Take();
    Result := THqlNode.Create(hnIsNull, At);
    Result.Children.Add(Left);
    Result.Negated := AcceptWord('not');
    if AcceptWord('empty') then
      Result.Kind := hnIsEmpty
    else if AcceptWord('distinct') then
    begin
      NeedWord('from');
      Result.Kind := hnDistinctFrom;
      Result.Children.Add(ParseValue());
    end
    else if IsWord('true') or IsWord('false') then
    begin
      Result.Kind := hnIsTrue;
      Result.IntValue := Ord(Take().Lower = 'true');
    end
    else
      NeedWord('null');
    Exit;
  end;
  Negated := IsWord('not') and (IsWordAfter('like') or IsWordAfter('ilike') or IsWordAfter('in') or IsWordAfter('between') or IsWordAfter('member'));
  if Negated then
    Take();
  if AcceptWord('member') then
  begin
    { x member of a.Books: x is one of the items of the list }
    AcceptWord('of');
    Result := Pair(hnMember, At, Left, ParseValue());
    Result.Negated := Negated;
    Exit;
  end;
  if IsWord('like') or IsWord('ilike') then
  begin
    Symbol := Take().Lower;
    Result := Pair(hnLike, At, Left, ParseValue());
    Result.Text := Symbol;
    Result.Negated := Negated;
    if AcceptWord('escape') then
    begin
      if (Peek().Kind <> htText) and (Peek().Kind <> htParam) then
        raise Stopped(OrmFaultText('hql-word-escape', ['']));
      Result.Children.Add(ParsePrimary());
    end;
  end
  else if AcceptWord('in') then
  begin
    Result := THqlNode.Create(hnIn, At);
    Result.Negated := Negated;
    Result.Children.Add(Left);
    if IsWord('elements') and IsSymbolAfter('(') then
    begin
      { x in elements(a.Books): the same as member of }
      Take();
      Take();
      Result := Pair(hnMember, At, Left, ParseValue());
      Result.Negated := Negated;
      NeedSymbol(')');
      Exit;
    end;
    if Peek().Kind = htParam then
    begin
      { in :ids: the parameter is the list }
      Result.Children.Add(ParsePrimary());
      Exit;
    end;
    NeedSymbol('(');
    { in (): a list with nothing in it }
    if AcceptSymbol(')') then
      Exit;
    if StartsQuery() then
      { in (select …): the values are the rows of a subquery }
      Result.Children.Add(ParseSubquery(hnSubquery, Peek().Position))
    else
    begin
      Result.Children.Add(ParseValue());
      while AcceptSymbol(',') do
        Result.Children.Add(ParseValue());
    end;
    NeedSymbol(')');
  end
  else if AcceptWord('between') then
  begin
    Result := THqlNode.Create(hnBetween, At);
    Result.Negated := Negated;
    Result.Children.Add(Left);
    Result.Children.Add(ParseValue());
    NeedWord('and');
    Result.Children.Add(ParseValue());
  end;
end;

{ A value: "||" joins texts, and binds less than + and - (as in HQL). }
function THqlParser.ParseValue: THqlNode;
var
  At: Int;
begin
  Result := ParseSum();
  while IsSymbol('||') do
  begin
    At := Take().Position;
    Result := Pair(hnConcat, At, Result, ParseSum());
  end;
end;

function THqlParser.ParseSum: THqlNode;
var
  At: Int;
  Symbol: string;
begin
  Result := ParseProduct();
  while IsSymbol('+') or IsSymbol('-') do
  begin
    At := Peek().Position;
    Symbol := Take().Text;
    Result := Pair(hnArithmetic, At, Result, ParseProduct());
    Result.Text := Symbol;
  end;
end;

function THqlParser.ParseProduct: THqlNode;
var
  At: Int;
  Symbol: string;
begin
  Result := ParseUnary();
  while IsSymbol('*') or IsSymbol('/') or IsSymbol('%') do
  begin
    At := Peek().Position;
    Symbol := Take().Text;
    Result := Pair(hnArithmetic, At, Result, ParseUnary());
    Result.Text := Symbol;
  end;
end;

function THqlParser.ParseUnary: THqlNode;
var
  At: Int;
begin
  if IsSymbol('+') then
  begin
    { +x is x, which must be a number }
    At := Take().Position;
    Result := THqlNode.Create(hnNegate, At);
    Result.Text := '+';
    Result.Children.Add(ParseUnary());
    Exit;
  end;
  if IsSymbol('-') then
  begin
    At := Take().Position;
    Result := ParseUnary();
    if Result.Kind = hnInteger then
      Result.IntValue := -Result.IntValue
    else if Result.Kind = hnFloat then
      Result.FloatValue := -Result.FloatValue
    else
    begin
      Result := Pair(hnNegate, At, Result, nil);
      Result.Children.Delete(1);
      Result.Text := '-';
    end;
    Result.Position := At;
    Exit;
  end;
  Result := ParsePrimary();
end;

{ "case" begins an expression, unless what follows says that it is the name of a property or of an alias. }
function THqlParser.StartsCase: Boolean;
var
  After: THqlToken;
begin
  After := Peek();
  case After.Kind of
    htEnd: Result := False;
    htSymbol: Result := After.Text = '(';
    htWord:
      Result := (not IsReserved(After.Lower) or (After.Lower = 'left') or (After.Lower = 'right'))
        and (After.Lower <> 'is') and (After.Lower <> 'in') and (After.Lower <> 'like') and (After.Lower <> 'ilike')
        and (After.Lower <> 'between') and (After.Lower <> 'member') and (After.Lower <> 'asc') and (After.Lower <> 'desc')
        and (After.Lower <> 'nulls') and (After.Lower <> 'then') and (After.Lower <> 'else') and (After.Lower <> 'end')
        and not StartsLimit();
  else
    Result := True;
  end;
end;

{ "case" has been read. }
function THqlParser.ParseCase(At: Int): THqlNode;
begin
  Result := THqlNode.Create(hnCase, At);
  if not IsWord('when') then
  begin
    Result.IntValue := 1;
    Result.Children.Add(ParseValue());
  end;
  repeat
    NeedWord('when');
    if Result.IntValue = 1 then
      Result.Children.Add(ParseValue())
    else
      Result.Children.Add(ParseOr());
    NeedWord('then');
    Result.Children.Add(ParseValue());
  until not IsWord('when');
  if AcceptWord('else') then
    Result.Children.Add(ParseValue());
  NeedWord('end');
end;

{ The next word, which must be one of these. }
function THqlParser.OneOf(const Names: array of string): string;
var
  Index: Int;
  Wanted: string;
begin
  Wanted := '';
  for Index := 0 to High(Names) do
  begin
    if AcceptWord(Names[Index]) then
      Exit(Names[Index]);
    if Index > 0 then
      Wanted := Wanted + ', ';
    Wanted := Wanted + Names[Index];
  end;
  raise Stopped(Wanted);
end;

{ One character, for trim and pad: a text or a parameter. Whoever translates it counts it. }
function THqlParser.ParseCharacter: THqlNode;
begin
  if (Peek().Kind <> htText) and (Peek().Kind <> htParam) then
    raise Stopped(OrmFaultText('hql-word-escape', ['']));
  Result := ParsePrimary();
end;

{ trim(x), trim([leading | trailing | both] [character] from x). }
function THqlParser.ParseTrim(Name: THqlToken): THqlNode;
var
  After: THqlToken;
  Side: string;
begin
  Result := THqlNode.Create(hnFunction, Name.Position);
  Result.Text := 'trim';
  Side := '';
  After := FTokens[FNext + 1];
  if (IsWord('leading') or IsWord('trailing') or IsWord('both'))
      and ((After.Kind = htText) or (After.Kind = htParam) or ((After.Kind = htWord) and (After.Lower = 'from'))) then
    Side := Take().Lower;
  if (Side = '') and ((Peek().Kind = htText) or (Peek().Kind = htParam)) and IsWordAfter('from') then
    Side := 'both';
  if Side <> '' then
  begin
    Result.Text := 'trim ' + Side;
    if not IsWord('from') then
      Result.Children.Add(ParseCharacter());
    NeedWord('from');
  end;
  if IsSymbol(')') then
    Exit;
  Result.Children.Add(ParseValue());
  while (Side = '') and AcceptSymbol(',') do
    Result.Children.Add(ParseValue());
end;

{ A function: its name and the open parenthesis have been read. }
function THqlParser.ParseCall(Name: THqlToken): THqlNode;
var
  Wanted: string;
begin
  if Name.Lower = 'trim' then
  begin
    Result := ParseTrim(Name);
    NeedSymbol(')');
    Exit;
  end;
  Result := THqlNode.Create(hnFunction, Name.Position);
  Result.Text := Name.Lower;
  if Name.Lower = 'extract' then
  begin
    Wanted := OneOf(['year', 'month', 'day', 'hour', 'minute', 'second', 'date', 'time']);
    if (Wanted = 'date') or (Wanted = 'time') then
      Wanted := 'cast ' + Wanted;
    Result.Text := Wanted;
    NeedWord('from');
    Result.Children.Add(ParseValue());
  end
  else if not IsSymbol(')') then
  begin
    Result.Children.Add(ParseValue());
    if Name.Lower = 'cast' then
    begin
      NeedWord('as');
      { the names of Hibernate (those of Java) and of Pascal }
      Wanted := OneOf(['string', 'integer', 'int', 'long', 'int64', 'double', 'float', 'float64', 'localdate', 'tdate', 'date', 'localtime',
        'ttime', 'time', 'localdatetime', 'tdatetime', 'datetime']);
      if Wanted = 'string' then
        Result.Text := 'cast text'
      else if (Wanted = 'integer') or (Wanted = 'int') or (Wanted = 'long') or (Wanted = 'int64') then
        Result.Text := 'cast integer'
      else if (Wanted = 'double') or (Wanted = 'float') or (Wanted = 'float64') then
        Result.Text := 'cast float'
      else if Pos('datetime', Wanted) >= 0 then
        Result.Text := 'cast datetime'
      else if Pos('date', Wanted) >= 0 then
        Result.Text := 'cast date'
      else
        Result.Text := 'cast time';
    end
    else if (Name.Lower = 'position') and AcceptWord('in') then
      Result.Children.Add(ParseValue())
    else if (Name.Lower = 'substring') and AcceptWord('from') then
    begin
      Result.Children.Add(ParseValue());
      if AcceptWord('for') then
        Result.Children.Add(ParseValue());
    end
    else if (Name.Lower = 'pad') and AcceptWord('with') then
    begin
      Result.Children.Add(ParseValue());
      Result.Text := 'pad ' + OneOf(['leading', 'trailing']);
      if not IsSymbol(')') then
        Result.Children.Add(ParseCharacter())
      else
      begin
        Result.Children.Add(THqlNode.Create(hnText, Peek().Position));
        Result.Children[2].Text := ' ';
      end;
    end
    else
      while AcceptSymbol(',') do
        Result.Children.Add(ParseValue());
  end;
  if (Name.Lower = 'str') and (Result.Children.Count = 1) then
    Result.Text := 'cast text';
  NeedSymbol(')');
end;

function THqlParser.ParsePrimary: THqlNode;
var
  Token: THqlToken;
  Tuple: THqlNode;
begin
  Token := Peek();
  case Token.Kind of
    htInteger:
      begin
        Take();
        Result := THqlNode.Create(hnInteger, Token.Position);
        Result.IntValue := Token.IntValue;
      end;
    htFloat:
      begin
        Take();
        Result := THqlNode.Create(hnFloat, Token.Position);
        Result.FloatValue := Token.FloatValue;
      end;
    htText:
      begin
        Take();
        Result := THqlNode.Create(hnText, Token.Position);
        Result.Text := Token.Text;
      end;
    htParam:
      begin
        Take();
        Result := THqlNode.Create(hnParam, Token.Position);
        Result.Text := LowerCase(Token.Text);
        if FParams.IndexOf(Result.Text) < 0 then
          FParams.Add(Result.Text);
      end;
    htWord:
      begin
        Take();
        if (Token.Lower = 'true') or (Token.Lower = 'false') then
        begin
          Result := THqlNode.Create(hnBoolean, Token.Position);
          Result.IntValue := Ord(Token.Lower = 'true');
        end
        else if Token.Lower = 'null' then
          Result := THqlNode.Create(hnNull, Token.Position)
        else if (Token.Lower = 'case') and StartsCase() then
          Result := ParseCase(Token.Position)
        else if (Token.Lower = 'exists') and IsWord('elements') and IsSymbolAfter('(') then
        begin
          { exists elements(a.Books): the list is not empty }
          Take();
          Take();
          Result := THqlNode.Create(hnIsEmpty, Token.Position);
          Result.Children.Add(ParseValue());
          Result.Negated := True;
          NeedSymbol(')');
        end
        else if (Token.Lower = 'exists') and IsSymbol('(') then
        begin
          Take();
          if not StartsQuery() then
            raise Stopped(OrmFaultText('hql-word-sub', ['']));
          Result := ParseSubquery(hnExists, Token.Position);
          NeedSymbol(')');
        end
        else if IsSymbol('(') and ((Token.Lower = 'min') or (Token.Lower = 'max')) and IsWordAfter('elements')
          and (FTokens[FNext + 2].Text = '(') and (FTokens[FNext + 2].Kind = htSymbol) then
        begin
          { max(elements(a.Books)): a query of its own, not a count of the rows }
          FNext := FNext + 3;
          Result := THqlNode.Create(hnElements, Token.Position);
          Result.Text := Token.Lower;
          Result.Children.Add(ParseValue());
          NeedSymbol(')');
          NeedSymbol(')');
        end
        else if IsSymbol('(') and ((Token.Lower = 'count') or (Token.Lower = 'sum') or (Token.Lower = 'min') or (Token.Lower = 'max')
          or (Token.Lower = 'avg')) then
        begin
          Take();
          Result := THqlNode.Create(hnAggregate, Token.Position);
          Result.Text := Token.Lower;
          if (Token.Lower = 'count') and IsSymbol('*') then
            Take()
          else
          begin
            Result.Distinct := AcceptWord('distinct');
            Result.Children.Add(ParseValue());
          end;
          NeedSymbol(')');
        end
        else if IsSymbol('(') then
        begin
          Take();
          Result := ParseCall(Token);
        end
        else if ((Token.Lower = 'local') and (IsWord('date') or IsWord('time') or IsWord('datetime')))
          or ((Token.Lower = 'current') and (IsWord('date') or IsWord('time') or IsWord('timestamp'))) then
        begin
          { local date: two words; "current timestamp" is its old name for a date with time }
          Result := THqlNode.Create(hnFunction, Token.Position);
          Result.Text := 'local ' + Take().Lower;
          if Result.Text = 'local timestamp' then
            Result.Text := 'local datetime';
        end
        else
        begin
          if IsReserved(Token.Lower) then
          begin
            FNext := FNext - 1;
            raise Stopped(OrmFaultText('hql-word-value', ['']));
          end;
          Result := THqlNode.Create(hnPath, Token.Position);
          Result.Names.Add(Token.Text);
          while AcceptSymbol('.') do
          begin
            if Peek().Kind <> htWord then
              raise Stopped(OrmFaultText('hql-word-name', ['']));
            Result.Names.Add(Take().Text);
          end;
        end;
      end;
  else
    begin
      if IsSymbol('(') then
      begin
        Take();
        if StartsQuery() then
          Result := ParseSubquery(hnSubquery, Token.Position)
        else
        begin
          Result := ParseOr();
          if IsSymbol(',') then
          begin
            { (a, b): several values, compared together }
            Tuple := THqlNode.Create(hnTuple, Token.Position);
            Tuple.Children.Add(Result);
            while AcceptSymbol(',') do
              Tuple.Children.Add(ParseValue());
            Result := Tuple;
          end;
        end;
        NeedSymbol(')');
      end
      else
        raise Stopped(OrmFaultText('hql-word-value', ['']));
    end;
  end;
end;

function THqlParser.StartsQuery: Boolean;
begin
  Result := QueryAt(FNext);
end;

{ True if a query starts at that token: "select", "from", or a query between parentheses with something after
  it that only a query has ("(select …) union …"). With nothing after it, "((select …))", or with a value's
  sign, "((select …) + 1)", it is a value between parentheses. }
function THqlParser.QueryAt(Index: Int): Boolean;
var
  After: THqlToken;
  Depth, Finish: Int;
begin
  Result := False;
  if FTokens[Index].Kind = htWord then
    Exit((FTokens[Index].Lower = 'select') or (FTokens[Index].Lower = 'from'));
  if (FTokens[Index].Kind <> htSymbol) or (FTokens[Index].Text <> '(') or not QueryAt(Index + 1) then
    Exit;
  Finish := Index + 1;
  Depth := 1;
  while (Depth > 0) and (FTokens[Finish].Kind <> htEnd) do
  begin
    if (FTokens[Finish].Kind = htSymbol) and (FTokens[Finish].Text = '(') then
      Depth := Depth + 1
    else if (FTokens[Finish].Kind = htSymbol) and (FTokens[Finish].Text = ')') then
      Depth := Depth - 1;
    Finish := Finish + 1;
  end;
  After := FTokens[Finish];
  Result := (After.Kind = htWord) and ((After.Lower = 'union') or (After.Lower = 'intersect') or (After.Lower = 'except')
    or (After.Lower = 'order') or (After.Lower = 'limit') or (After.Lower = 'offset') or (After.Lower = 'fetch'));
end;

function THqlParser.ParseSubquery(NodeKind: THqlNodeKind; At: Int): THqlNode;
var
  Leading: Boolean;
begin
  Result := THqlNode.Create(NodeKind, At);
  Leading := FLeading;
  FLeading := False;
  Result.Sub := ParseWhole(True);
  FLeading := Leading;
end;

function THqlParser.Parse(const Source: string): THqlStatement;
begin
  FSource := Source;
  FNext := 0;
  FParams := TList<String>.Create();
  FLeading := False;
  Tokenize();
  if AcceptWord('update') then
    Result := ParseUpdate()
  else if AcceptWord('delete') then
    Result := ParseDelete()
  else
  begin
    Result := ParseWhole(False);
    if Peek().Kind <> htEnd then
      raise Stopped(OrmFaultText('hql-word-end', ['']));
  end;
end;

{ The class whose rows change, and its alias. }
procedure THqlParser.ParseTarget(Into: THqlStatement);
begin
  if (Peek().Kind <> htWord) or IsReserved(Peek().Lower) then
    raise Stopped(OrmFaultText('hql-word-class', ['']));
  Into.ClassPosition := Peek().Position;
  Into.EntityName := Take().Text;
  if AcceptWord('as') then
  begin
    if (Peek().Kind <> htWord) or IsReserved(Peek().Lower) then
      raise Stopped(OrmFaultText('hql-word-alias', ['']));
    Into.Alias := Take().Lower;
  end
  else if (Peek().Kind = htWord) and not IsReserved(Peek().Lower) and not ((Into.Action = haUpdate) and IsWord('set')) then
    Into.Alias := Take().Lower;
end;

{ After "update": "[versioned] Class [[as] alias] set path = value, … [where condition]". }
function THqlParser.ParseUpdate: THqlStatement;
var
  Item: THqlAssignment;
begin
  Result := NewStatement();
  Result.Action := haUpdate;
  { a word of the language only when a class follows }
  Result.Versioned := IsWord('versioned') and (FTokens[FNext + 1].Kind = htWord) and not IsWordAfter('set') and not IsWordAfter('as');
  if Result.Versioned then
    Take();
  ParseTarget(Result);
  NeedWord('set');
  repeat
    Item := THqlAssignment.Create();
    if (Peek().Kind <> htWord) or IsReserved(Peek().Lower) then
      raise Stopped(OrmFaultText('hql-word-name', ['']));
    Item.Path := ParsePrimary();
    if Item.Path.Kind <> hnPath then
      raise StoppedAt(Item.Path.Position, OrmFaultText('hql-word-name', ['']), '«' + Item.Path.Text + '»');
    NeedSymbol('=');
    Item.Value := ParseValue();
    Result.Assignments.Add(Item);
  until not AcceptSymbol(',');
  if AcceptWord('where') then
    Result.Where := ParseOr();
  if Peek().Kind <> htEnd then
    raise Stopped(OrmFaultText('hql-word-end', ['']));
end;

{ After "delete": "[from] Class [[as] alias] [where condition]". }
function THqlParser.ParseDelete: THqlStatement;
begin
  Result := NewStatement();
  Result.Action := haDelete;
  AcceptWord('from');
  ParseTarget(Result);
  if AcceptWord('where') then
    Result.Where := ParseOr();
  if Peek().Kind <> htEnd then
    raise Stopped(OrmFaultText('hql-word-end', ['']));
end;

{ "select …": at the start, or after everything but the order, as HQL allows. }
procedure THqlParser.ParseSelect(Into: THqlStatement);
var
  Chosen: THqlSelected;
begin
  Into.Distinct := AcceptWord('distinct');
  repeat
    Chosen := THqlSelected.Create();
    Chosen.Value := ParseValue();
    Chosen.Name := '';
    if AcceptWord('as') then
    begin
      if Peek().Kind <> htWord then
        raise Stopped(OrmFaultText('hql-word-alias', ['']));
      Chosen.Name := Take().Lower;
    end
    else if StartsAlias() then
      Chosen.Name := Take().Lower;
    Into.Selected.Add(Chosen);
  until not AcceptSymbol(',');
end;

{ What follows "limit" and "offset". }
function THqlParser.ParseRowNumber: THqlNode;
begin
  if (Peek().Kind <> htInteger) and (Peek().Kind <> htParam) then
    raise Stopped(OrmFaultText('hql-word-rows', ['']));
  Result := ParsePrimary();
end;

{ One join, or one more class after a comma. }
function THqlParser.ParseJoin(Nested: Boolean): THqlJoin;
begin
  Result := THqlJoin.Create();
  Result.Position := Peek().Position;
  Result.Inner := True;
  Result.IsRight := False;
  Result.IsCross := False;
  Result.IsRoot := False;
  Result.Fetch := False;
  Result.Alias := '';
  Result.AliasPosition := 0;
  Result.Extra := nil;
  if AcceptSymbol(',') then
    Result.IsRoot := True
  else if AcceptWord('cross') then
    Result.IsCross := True
  else if AcceptWord('left') then
  begin
    Result.Inner := False;
    AcceptWord('outer');
  end
  else if AcceptWord('right') then
  begin
    Result.IsRight := True;
    AcceptWord('outer');
  end
  else
    AcceptWord('inner');
  if not Result.IsRoot then
    NeedWord('join');
  if Result.IsRoot or Result.IsCross then
  begin
    if (Peek().Kind <> htWord) or IsReserved(Peek().Lower) then
      raise Stopped(OrmFaultText('hql-word-class', ['']));
    Result.Path := THqlNode.Create(hnPath, Peek().Position);
    Result.Path.Names.Add(Take().Text);
  end
  else
  begin
    if Nested and IsWord('fetch') then
      raise Stopped(OrmFaultText('hql-word-no-fetch', ['']));
    Result.Fetch := AcceptWord('fetch');
    if (Peek().Kind <> htWord) or IsReserved(Peek().Lower) then
      raise Stopped(OrmFaultText('hql-word-name', ['']));
    Result.Path := ParsePrimary();
    if Result.Path.Kind <> hnPath then
      raise StoppedAt(Result.Path.Position, OrmFaultText('hql-word-name', ['']), '«' + Result.Path.Text + '»');
  end;
  if AcceptWord('as') then
  begin
    if (Peek().Kind <> htWord) or IsReserved(Peek().Lower) then
      raise Stopped(OrmFaultText('hql-word-alias', ['']));
    Result.AliasPosition := Peek().Position;
    Result.Alias := Take().Lower;
  end
  else if StartsAlias() and not StartsJoinCondition() then
  begin
    Result.AliasPosition := Peek().Position;
    Result.Alias := Take().Lower;
  end;
  if Result.IsRoot or Result.IsCross then
    Exit;
  if AcceptWord('with') or AcceptWord('on') then
    Result.Extra := ParseOr();
end;

{ A statement with nothing in it; all those of a text share its parameters. }
function THqlParser.NewStatement: THqlStatement;
begin
  Result := THqlStatement.Create();
  Result.Action := haSelect;
  Result.Versioned := False;
  Result.Assignments := TList<THqlAssignment>.Create();
  Result.CheckedFor := 0;
  Result.Source := FSource;
  Result.Alias := '';
  Result.Where := nil;
  Result.Orders := TList<THqlOrder>.Create();
  Result.Limit := nil;
  Result.Offset := nil;
  Result.Params := FParams;
  Result.Members := TList<THqlStatement>.Create();
  Result.Operators := TList<String>.Create();
  Result.SourcePath := nil;
  Result.Selected := TList<THqlSelected>.Create();
  Result.Distinct := False;
  Result.Groups := TList<THqlNode>.Create();
  Result.Having := nil;
  Result.Joins := TList<THqlJoin>.Create();
end;

{ Queries, one or several put together, and their order: the whole text, or (Nested) what is between
  parentheses inside another query, which stops at its closing parenthesis.
  "query union [all] | intersect | except query … [order by …] [limit …] [offset …]": the order and the limits
  are those of the whole; a query between parentheses can have its own. }
function THqlParser.ParseWhole(Nested: Boolean): THqlStatement;
var
  First, Each: THqlStatement;
  Operator_: string;
  At, Index: Int;
begin
  First := ParseMember(Nested);
  if not StartsSet() then
  begin
    { "(from TBook b limit 5)": it has all it can have; with an order only, one after it takes its place }
    if (First.Limit = nil) and (First.Offset = nil) then
    begin
      if IsWord('order') then
        First.Orders.Clear();
      ParseOrder(First);
    end;
    Exit(First);
  end;
  Result := NewStatement();
  Result.EntityName := First.EntityName;
  Result.ClassPosition := First.ClassPosition;
  Result.Members.Add(First);
  while StartsSet() do
  begin
    At := Peek().Position;
    Operator_ := Take().Lower;
    if AcceptWord('all') then
    begin
      if Operator_ <> 'union' then
        raise OrmFault('hql-set-all', [IntToStr(At + 1), Operator_]);
      Operator_ := 'union all';
    end;
    { the databases do not agree on which comes first }
    for Index := 0 to Result.Operators.Count - 1 do
      if (Result.Operators[Index] = 'intersect') <> (Operator_ = 'intersect') then
        raise OrmFault('hql-set-mixed', [IntToStr(At + 1), Result.Operators[Index], Operator_]);
    Each := ParseMember(Nested);
    Result.Operators.Add(Operator_);
    Result.Members.Add(Each);
  end;
  ParseOrder(Result);
end;

{ One of the queries put together: as it is, or between parentheses. }
function THqlParser.ParseMember(Nested: Boolean): THqlStatement;
begin
  if not IsSymbol('(') then
    Exit(ParseQuery(Nested));
  Take();
  Result := ParseWhole(Nested);
  NeedSymbol(')');
end;

{ One query, without its order. A nested one gives no objects: no "fetch"; and can start from a link of the
  query around it, "from a.Books b". }
function THqlParser.ParseQuery(Nested: Boolean): THqlStatement;
begin
  Result := NewStatement();
  if AcceptWord('select') then
  begin
    FLeading := True;
    ParseSelect(Result);
  end;
  FLeading := False;
  NeedWord('from');
  if (Peek().Kind <> htWord) or IsReserved(Peek().Lower) then
    raise Stopped(OrmFaultText('hql-word-class', ['']));
  Result.ClassPosition := Peek().Position;
  if Nested and IsSymbolAfter('.') then
  begin
    Result.EntityName := '';
    Result.SourcePath := ParsePrimary();
  end
  else
    Result.EntityName := Take().Text;
  if AcceptWord('as') then
  begin
    if (Peek().Kind <> htWord) or IsReserved(Peek().Lower) then
      raise Stopped(OrmFaultText('hql-word-alias', ['']));
    Result.Alias := Take().Lower;
  end
  else if StartsAlias() then
    Result.Alias := Take().Lower;
  while IsWord('join') or IsWord('inner') or IsWord('left') or IsWord('right') or StartsCross() or IsSymbol(',') do
    Result.Joins.Add(ParseJoin(Nested));
  if AcceptWord('where') then
    Result.Where := ParseOr();
  if AcceptWord('group') then
  begin
    NeedWord('by');
    repeat
      Result.Groups.Add(ParseValue());
    until not AcceptSymbol(',');
  end;
  if AcceptWord('having') then
    Result.Having := ParseOr();
  if (Result.Selected.Count = 0) and AcceptWord('select') then
    ParseSelect(Result);
end;

{ "order by", "limit", "offset" and "fetch first", if they are there. }
procedure THqlParser.ParseOrder(Into: THqlStatement);
var
  Item: THqlOrder;
begin
  if AcceptWord('order') then
  begin
    NeedWord('by');
    repeat
      Item := THqlOrder.Create();
      Item.Value := ParseValue();
      Item.Descending := False;
      Item.Nulls := hoNullsAsDatabase;
      if AcceptWord('desc') then
        Item.Descending := True
      else
        AcceptWord('asc');
      if AcceptWord('nulls') then
        if AcceptWord('first') then
          Item.Nulls := hoNullsFirst
        else
        begin
          if not IsWord('last') then
            raise Stopped('«first», «last»');
          Take();
          Item.Nulls := hoNullsLast;
        end;
      Into.Orders.Add(Item);
    until not AcceptSymbol(',');
  end;
  if AcceptWord('limit') then
    Into.Limit := ParseRowNumber();
  if AcceptWord('offset') then
  begin
    Into.Offset := ParseRowNumber();
    if not AcceptWord('rows') then
      AcceptWord('row');
  end;
  if (Into.Limit = nil) and AcceptWord('fetch') then
  begin
    { the long form of "limit" }
    if not AcceptWord('first') and not AcceptWord('next') then
      raise Stopped('«first», «next»');
    Into.Limit := ParseRowNumber();
    if not AcceptWord('rows') and not AcceptWord('row') then
      raise Stopped('«rows»');
    NeedWord('only');
  end;
end;

function HqlParse(const Source: string): THqlStatement;
var
  Parser: THqlParser;
begin
  Parser := THqlParser.Create();
  Result := Parser.Parse(Source);
end;

end.
