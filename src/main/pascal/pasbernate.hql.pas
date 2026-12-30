{ The query language: a text about classes and properties, in the manner of Hibernate's HQL.

    from TBook b where b.Author.Name = :name and (b.Pages > 100 or b.Title like 'Il %') order by b.Title
    select distinct a from TAuthor a join a.Books b where b.Pages > 100
    select a.Name, count(b), max(b.Pages) as longest from TAuthor a left join a.Books b group by a.Name having count(b) > 0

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
    hnSubquery, hnQuantified,
    { conditions }
    hnCompare, hnLike, hnIn, hnBetween, hnIsNull, hnIsEmpty, hnAnd, hnOr, hnNot, hnExists, hnMember);

  THqlStatement = class;

  { A node of the tree. Which fields count depends on the kind:
    hnPath        Names (b, Author, Name)
    hnInteger     IntValue          hnFloat  FloatValue      hnText  Text
    hnBoolean     IntValue (0, 1)   hnParam  Text (the name, lowercase)
    hnFunction    Text (the name, lowercase), Children (the arguments)
    hnAggregate   Text (count, sum, min, max, avg), Children[0] (none for count of all), Distinct
    hnNegate      Children[0]
    hnArithmetic  Text (+ - * /), Children[0], Children[1]
    hnCompare     Text (= <> < <= > >=), Children[0], Children[1]
    hnLike        Children[0], Children[1], Negated
    hnSubquery    Sub (a query between parentheses, used as a value)
    hnQuantified  Sub, Text (all, any): every row or some row of the query, at the right of a comparison
    hnExists      Sub
    hnIn          Children[0] and then the values of the list (or one hnSubquery), Negated
    hnBetween     Children[0], Children[1] (low), Children[2] (high), Negated
    hnIsNull      Children[0], Negated
    hnIsEmpty     Children[0] (the path of a list), Negated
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
  end;

  { One thing selected: a value and, after "as", its name (lowercase; '' if none). }
  THqlSelected = class
  public
    Value: THqlNode;
    Name: string;
  end;

  { A join written in the query: "[inner | left [outer]] join [fetch] path [[as] alias] [with condition]". }
  THqlJoin = class
  public
    Position: Int;
    { the linked object or the list to join: b.Author, a.Books }
    Path: THqlNode;
    { lowercase; '' if none }
    Alias: string;
    AliasPosition: Int;
    { inner: a row with nothing to join is dropped; otherwise (left) it stays }
    Inner: Boolean;
    { the linked object is read too, into the property of its owner }
    Fetch: Boolean;
    { one more condition for the join; nil if none }
    Extra: THqlNode;
  end;

  { A query, read. }
  THqlStatement = class
  public
    Source: string;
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
    FStatement: THqlStatement;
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
    function ParseSum: THqlNode;
    function ParseProduct: THqlNode;
    function ParseUnary: THqlNode;
    function ParsePrimary: THqlNode;
    function ParseQuery(Nested: Boolean): THqlStatement;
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
    or (Kind = hnIsEmpty) or (Kind = hnAnd) or (Kind = hnOr) or (Kind = hnNot) or (Kind = hnExists) or (Kind = hnMember);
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
      if (Two = '<>') or (Two = '!=') or (Two = '<=') or (Two = '>=') then
      begin
        Add(htSymbol, Two);
        Index := Index + 2;
      end
      else if (Sign = '(') or (Sign = ')') or (Sign = ',') or (Sign = '.') or (Sign = '=') or (Sign = '<') or (Sign = '>')
        or (Sign = '+') or (Sign = '-') or (Sign = '*') or (Sign = '/') then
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

{ The words that cannot be an alias: after the class, one of these starts the next part. }
function THqlParser.IsReserved(const Lower: string): Boolean;
begin
  Result := (Lower = 'where') or (Lower = 'order') or (Lower = 'group') or (Lower = 'having') or (Lower = 'join')
    or (Lower = 'inner') or (Lower = 'left') or (Lower = 'right') or (Lower = 'full') or (Lower = 'fetch')
    or (Lower = 'with') or (Lower = 'as') or (Lower = 'from') or (Lower = 'select') or (Lower = 'and') or (Lower = 'or')
    or (Lower = 'not');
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
  Left := ParseSum();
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
        if not StartsQuery() then
          raise Stopped(OrmFaultText('hql-word-sub', ['']));
        Right := ParseSubquery(hnQuantified, Quantifier.Position);
        if (Quantifier.Lower = 'all') or (Quantifier.Lower = 'every') then
          Right.Text := 'all'
        else
          Right.Text := 'any';
        NeedSymbol(')');
        Result := Pair(hnCompare, At, Left, Right);
      end
      else
        Result := Pair(hnCompare, At, Left, ParseSum());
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
    else
      NeedWord('null');
    Exit;
  end;
  Negated := IsWord('not') and (IsWordAfter('like') or IsWordAfter('in') or IsWordAfter('between') or IsWordAfter('member'));
  if Negated then
    Take();
  if AcceptWord('member') then
  begin
    { x member of a.Books: x is one of the items of the list }
    AcceptWord('of');
    Result := Pair(hnMember, At, Left, ParseSum());
    Result.Negated := Negated;
    Exit;
  end;
  if AcceptWord('like') then
  begin
    Result := Pair(hnLike, At, Left, ParseSum());
    Result.Negated := Negated;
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
      Result := Pair(hnMember, At, Left, ParseSum());
      Result.Negated := Negated;
      NeedSymbol(')');
      Exit;
    end;
    NeedSymbol('(');
    if StartsQuery() then
      { in (select …): the values are the rows of a subquery }
      Result.Children.Add(ParseSubquery(hnSubquery, Peek().Position))
    else
    begin
      Result.Children.Add(ParseSum());
      while AcceptSymbol(',') do
        Result.Children.Add(ParseSum());
    end;
    NeedSymbol(')');
  end
  else if AcceptWord('between') then
  begin
    Result := THqlNode.Create(hnBetween, At);
    Result.Negated := Negated;
    Result.Children.Add(Left);
    Result.Children.Add(ParseSum());
    NeedWord('and');
    Result.Children.Add(ParseSum());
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
  while IsSymbol('*') or IsSymbol('/') do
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
    end;
    Result.Position := At;
    Exit;
  end;
  Result := ParsePrimary();
end;

function THqlParser.ParsePrimary: THqlNode;
var
  Token: THqlToken;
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
        if FStatement.Params.IndexOf(Result.Text) < 0 then
          FStatement.Params.Add(Result.Text);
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
        else if (Token.Lower = 'exists') and IsWord('elements') and IsSymbolAfter('(') then
        begin
          { exists elements(a.Books): the list is not empty }
          Take();
          Take();
          Result := THqlNode.Create(hnIsEmpty, Token.Position);
          Result.Children.Add(ParseSum());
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
            Result.Children.Add(ParseSum());
          end;
          NeedSymbol(')');
        end
        else if IsSymbol('(') then
        begin
          Take();
          Result := THqlNode.Create(hnFunction, Token.Position);
          Result.Text := Token.Lower;
          if not IsSymbol(')') then
          begin
            Result.Children.Add(ParseSum());
            while AcceptSymbol(',') do
              Result.Children.Add(ParseSum());
          end;
          NeedSymbol(')');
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
          Result := ParseOr();
        NeedSymbol(')');
      end
      else
        raise Stopped(OrmFaultText('hql-word-value', ['']));
    end;
  end;
end;

function THqlParser.StartsQuery: Boolean;
begin
  Result := IsWord('select') or IsWord('from');
end;

function THqlParser.ParseSubquery(NodeKind: THqlNodeKind; At: Int): THqlNode;
begin
  Result := THqlNode.Create(NodeKind, At);
  Result.Sub := ParseQuery(True);
end;

function THqlParser.Parse(const Source: string): THqlStatement;
begin
  FSource := Source;
  FNext := 0;
  FStatement := nil;
  Tokenize();
  Result := ParseQuery(False);
end;

{ A query: the whole text, or (Nested) one between parentheses inside another. A nested one gives
  no objects and is not ordered: no "fetch", no "order by"; it stops at its closing parenthesis. }
function THqlParser.ParseQuery(Nested: Boolean): THqlStatement;
var
  Item: THqlOrder;
  Joined: THqlJoin;
  Chosen: THqlSelected;
begin
  Result := THqlStatement.Create();
  Result.CheckedFor := 0;
  Result.Source := FSource;
  Result.Alias := '';
  Result.Where := nil;
  Result.Orders := TList<THqlOrder>.Create();
  if Nested then
    Result.Params := FStatement.Params
  else
  begin
    Result.Params := TList<String>.Create();
    FStatement := Result;
  end;
  Result.Selected := TList<THqlSelected>.Create();
  Result.Distinct := False;
  Result.Groups := TList<THqlNode>.Create();
  Result.Having := nil;
  Result.Joins := TList<THqlJoin>.Create();
  if AcceptWord('select') then
  begin
    Result.Distinct := AcceptWord('distinct');
    repeat
      Chosen := THqlSelected.Create();
      Chosen.Value := ParseSum();
      Chosen.Name := '';
      if AcceptWord('as') then
      begin
        if Peek().Kind <> htWord then
          raise Stopped(OrmFaultText('hql-word-alias', ['']));
        Chosen.Name := Take().Lower;
      end;
      Result.Selected.Add(Chosen);
    until not AcceptSymbol(',');
  end;
  NeedWord('from');
  if (Peek().Kind <> htWord) or IsReserved(Peek().Lower) then
    raise Stopped(OrmFaultText('hql-word-class', ['']));
  Result.ClassPosition := Peek().Position;
  Result.EntityName := Take().Text;
  if AcceptWord('as') then
  begin
    if (Peek().Kind <> htWord) or IsReserved(Peek().Lower) then
      raise Stopped(OrmFaultText('hql-word-alias', ['']));
    Result.Alias := Take().Lower;
  end
  else if (Peek().Kind = htWord) and not IsReserved(Peek().Lower) then
    Result.Alias := Take().Lower;
  while IsWord('join') or IsWord('inner') or IsWord('left') do
  begin
    Joined := THqlJoin.Create();
    Joined.Position := Peek().Position;
    Joined.Inner := True;
    Joined.Alias := '';
    Joined.AliasPosition := 0;
    Joined.Extra := nil;
    if AcceptWord('left') then
    begin
      Joined.Inner := False;
      AcceptWord('outer');
    end
    else
      AcceptWord('inner');
    NeedWord('join');
    if Nested and IsWord('fetch') then
      raise Stopped(OrmFaultText('hql-word-no-fetch', ['']));
    Joined.Fetch := AcceptWord('fetch');
    if (Peek().Kind <> htWord) or IsReserved(Peek().Lower) then
      raise Stopped(OrmFaultText('hql-word-name', ['']));
    Joined.Path := ParsePrimary();
    if Joined.Path.Kind <> hnPath then
      raise StoppedAt(Joined.Path.Position, OrmFaultText('hql-word-name', ['']), '«' + Joined.Path.Text + '»');
    if AcceptWord('as') then
    begin
      if (Peek().Kind <> htWord) or IsReserved(Peek().Lower) then
        raise Stopped(OrmFaultText('hql-word-alias', ['']));
      Joined.AliasPosition := Peek().Position;
      Joined.Alias := Take().Lower;
    end
    else if (Peek().Kind = htWord) and not IsReserved(Peek().Lower) then
    begin
      Joined.AliasPosition := Peek().Position;
      Joined.Alias := Take().Lower;
    end;
    if AcceptWord('with') then
      Joined.Extra := ParseOr();
    Result.Joins.Add(Joined);
  end;
  if AcceptWord('where') then
    Result.Where := ParseOr();
  if AcceptWord('group') then
  begin
    NeedWord('by');
    repeat
      Result.Groups.Add(ParseSum());
    until not AcceptSymbol(',');
  end;
  if AcceptWord('having') then
    Result.Having := ParseOr();
  if Nested then
    Exit;
  if AcceptWord('order') then
  begin
    NeedWord('by');
    repeat
      Item := THqlOrder.Create();
      Item.Value := ParseSum();
      Item.Descending := False;
      if AcceptWord('desc') then
        Item.Descending := True
      else
        AcceptWord('asc');
      Result.Orders.Add(Item);
    until not AcceptSymbol(',');
  end;
  if Peek().Kind <> htEnd then
    raise Stopped(OrmFaultText('hql-word-end', ['']));
end;

function HqlParse(const Source: string): THqlStatement;
var
  Parser: THqlParser;
begin
  Parser := THqlParser.Create();
  Result := Parser.Parse(Source);
end;

end.
