{ The schema from the classes: the statements that create the tables of the mapped classes, in the
  manner of Hibernate's SchemaExport (hbm2ddl). It only writes the statements: running them, and
  when, is the host's choice (a first installation, a test database, the draft of a migration).

    Script := OrmSchemaScript(Names, odPostgres);    // Names: 'TAuthor', 'TBook'
    for Index := 0 to Script.Count - 1 do Connection.Exec(Script[Index]);

  What it writes: a table per mapped table (two classes on the same table give one table with the
  columns of both), the key as the column the database fills (integer primary key, bigserial,
  auto_increment), the table in the middle of every many-to-many link with its two columns as the
  key, an index on every column a link goes through; and, where the mapping says so, lengths
  (Length), not null, unique, foreign keys (ForeignKey). Every column but the key accepts NULL
  unless the mapping says NotNull, as in Hibernate. What it does not write: defaults, declared
  indexes, a unique over several columns, the precision of numbers, what a foreign key does when
  the row goes (no "on delete": the database refuses).

  The length of a text is varchar(n) everywhere. SQLite keeps it as a text and does not count the
  characters: there the length is only written down. On MySQL a text that is unique, a key or a
  link needs a length to be indexed: varchar(190) if none is declared. The column of a link to a
  text key has the length of the key, unless it declares its own.

  Two classes on the same table: what one says and the other does not say holds for the column
  (silence is not a contradiction); two different lengths are an error, as two different types.

  Foreign keys are written in the create table, and the tables in an order where the one pointed
  to is already there. Where tables point to each other in a circle no such order exists: there
  PostgreSQL and MySQL get an "alter table … add constraint" after the tables; SQLite, which
  cannot add a constraint later but accepts a reference to a table that is not there yet, gets
  them all in the create table. The table of a class that is not among those given must already
  be in the database. The name of each is fk_<table>_<column>. A unique column gets no other index.

  The types:
    integer          integer | bigint | bigint                    (SQLite | PostgreSQL | MySQL)
    Boolean          integer | integer | integer                  (text if it is stored as two texts)
    number           real | double precision | double
    text             text, varchar(n) with a length
    date             text | date | date
    time             text | time | time
    date with time   text | timestamp | datetime(3)
    instant          text | timestamp with time zone | datetime(3) }
unit pasbernate.schema;

interface

uses
  SysUtils, Generics.Collections, pasbernate.faults, pasbernate.meta, pasbernate.core;

type
  { Something the classes expect and the database does not have: a whole table (Columns is empty)
    or some columns of a table that is there. LinkName is the many-to-many link when the table is
    its table in the middle ('' otherwise). Detail is what the database said about the table. }
  TOrmSchemaGap = class
  public
    TypeName, LinkName, Database, Table, Detail: string;
    Columns: TList<String>;
    Plan: TOrmPlan;
    constructor Create;
    { In words, without Detail: "TBook: the table pb_books of the database «main» has no columns author_id, pages". }
    function Text: string;
  end;

{ The classes against the database, as Hibernate's hbm2ddl "validate": every table, every column,
  every table in the middle the mappings name and the database does not have. It reads no rows
  (a "where 1 = 0" for each question) and changes nothing. It looks at names, not at types; what
  the database has in addition is not its business. Outside a transaction. }
function OrmSchemaGaps(Db: TOrmDatabase; TypeNames: TList<String>): TList<TOrmSchemaGap>;
{ The draft of what is missing: the statements that would bring the database to the classes, for
  the developer to read, correct and save (as a migration, for instance). A table that is not
  there: its create table and its indexes; columns that are not there: an "alter table … add
  column" each, and the index if a link goes through one. Nothing is run. An empty list: nothing
  is missing.

  A column added to a table that may have rows: its foreign key and its "unique" go with it (on
  SQLite, which cannot add a unique column, a unique index after it). "not null" does not: the rows
  that are there have no value for it. The column is added without, and a comment in the line
  before says what to run once the rows are filled (on SQLite, which cannot do it, that the table
  must be made again). }
function OrmSchemaDraft(Db: TOrmDatabase; TypeNames: TList<String>): TList<String>;
{ The type of a column in that kind of database. }
function OrmColumnType(Column: TOrmColumn; IsKey: Boolean; Dialect: TOrmDialect): string;
{ The statements, in the order to run them: the tables of the classes, the tables in the middle,
  the indexes. An error (EOrmMapping) if a class is not described or not mapped, if a mapping does
  not hold, or if two classes give the same column of the same table two different types or lengths. }
function OrmSchemaScript(TypeNames: TList<String>; Dialect: TOrmDialect): TList<String>;

implementation

type
  { A column being put together: what the classes that store something in it say, together. }
  TSchemaColumn = class
  public
    Name: string;
    { the type, when it is not a text }
    PlainType: string;
    { HoldsKey: the column of a link }
    IsText, IsKey, HoldsKey, NotNull, Unique: Boolean;
    { 0: none declared }
    MaxLength: Int;
    { the type, and "primary key" for the key; not the other constraints }
    function TypeText(Dialect: TOrmDialect): string;
  end;

  TSchemaForeignKey = class
  public
    Name, Column, TargetTable, TargetColumn: string;
    { in a circle of tables: written after them }
    Apart: Boolean;
    { 'constraint … foreign key (…) references … (…)' }
    function Text: string;
  end;

  TSchemaIndex = class
  public
    Table, Column, Text: string;
  end;

  { A table being put together: its columns in order, its foreign keys. }
  TSchemaTable = class
  public
    Name: string;
    Columns: TList<TSchemaColumn>;
    ForeignKeys: TList<TSchemaForeignKey>;
    constructor Create(const TableName: string);
    { nil if there is none; case-insensitive }
    function ColumnNamed(const ColumnName: string): TSchemaColumn;
    procedure Refer(const ColumnName, TargetTable, TargetColumn: string);
  end;

  { The schema of some classes for one kind of database: the tables in the order to create them. }
  TSchema = class
  public
    Dialect: TOrmDialect;
    Tables, Middles: TList<TSchemaTable>;
    Indexes: TList<TSchemaIndex>;
    constructor Create(ForDialect: TOrmDialect);
    { nil if there is none; case-insensitive }
    function TableNamed(Among: TList<TSchemaTable>; const Name: string): TSchemaTable;
    procedure IndexOn(const TableName, ColumnName: string);
    procedure PutInOrder;
    function CreateTable(Table: TSchemaTable): string;
  end;

  { A statement of the draft: the table it creates ('' if it creates none) and those that must be
    there before, in lowercase. }
  TDraftStatement = class
  public
    Text, Creates: string;
    Needs: TList<String>;
    constructor Create(const Sql, TableCreated: string);
  end;

constructor TOrmSchemaGap.Create;
begin
  Columns := TList<String>.Create();
  LinkName := '';
  Detail := '';
end;

function TOrmSchemaGap.Text: string;
var
  Who, Listed: string;
  Index: Int;
begin
  Who := TypeName;
  if LinkName <> '' then
    Who := Who + '.' + LinkName;
  if Columns.Count = 0 then
  begin
    if LinkName <> '' then
      Exit(OrmFaultText('schema-no-middle', [Who, Database, Table]));
    Exit(OrmFaultText('schema-no-table', [Who, Database, Table]));
  end;
  Listed := '';
  for Index := 0 to Columns.Count - 1 do
  begin
    if Index > 0 then
      Listed := Listed + ', ';
    Listed := Listed + Columns[Index];
  end;
  if Columns.Count = 1 then
    Result := OrmFaultText('schema-no-column', [Who, Database, Table, Listed])
  else
    Result := OrmFaultText('schema-no-columns', [Who, Database, Table, Listed]);
end;

function OrmSchemaGaps(Db: TOrmDatabase; TypeNames: TList<String>): TList<TOrmSchemaGap>;
var
  Index, Inner: Int;
  Described: TOrmClass;
  Plan: TOrmPlan;
  Wanted: TList<String>;
  Link: TOrmLink;

  function Answers(const Database, Sql: string; out Said: string): Boolean;
  begin
    Result := True;
    Said := '';
    try
      Db.Prepare(Database, Sql);
      Db.EOF();
    except
      on E: Exception do
      begin
        Result := False;
        Said := E.Message;
      end;
    end;
  end;

  procedure Look(const LinkName, Table: string; Columns: TList<String>);
  var
    Gap: TOrmSchemaGap;
    Each: Int;
    Said, All: string;
  begin
    Gap := TOrmSchemaGap.Create();
    Gap.TypeName := Plan.TypeName;
    Gap.Plan := Plan;
    Gap.LinkName := LinkName;
    Gap.Database := Plan.Database;
    Gap.Table := Table;
    if not Answers(Plan.Database, 'select count(*) as row_count from ' + Table + ' where 1 = 0', Said) then
    begin
      Gap.Detail := Said;
      Result.Add(Gap);
      Exit;
    end;
    All := '';
    for Each := 0 to Columns.Count - 1 do
    begin
      if Each > 0 then
        All := All + ', ';
      All := All + Columns[Each];
    end;
    { one question for all the columns; one each only if that fails }
    if Answers(Plan.Database, 'select ' + All + ' from ' + Table + ' where 1 = 0', Said) then
      Exit;
    for Each := 0 to Columns.Count - 1 do
      if not Answers(Plan.Database, 'select ' + Columns[Each] + ' from ' + Table + ' where 1 = 0', Said) then
        Gap.Columns.Add(Columns[Each]);
    if Gap.Columns.Count > 0 then
      Result.Add(Gap);
  end;

begin
  Result := TList<TOrmSchemaGap>.Create();
  for Index := 0 to TypeNames.Count - 1 do
  begin
    Described := OrmClassNamed(TypeNames[Index]);
    Plan := nil;
    if Described <> nil then
      Plan := OrmPlanOf(Described.NewObject());
    if Plan = nil then
      raise OrmFault('schema-not-entity', [TypeNames[Index]]);
    Wanted := TList<String>.Create();
    for Inner := 0 to Plan.Columns.Count - 1 do
      if Plan.Columns[Inner].Formula = '' then
        Wanted.Add(Plan.Columns[Inner].Column);
    Look('', Plan.Table, Wanted);
    for Inner := 0 to Plan.Links.Count - 1 do
    begin
      Link := Plan.Links[Inner];
      if Link.Through = '' then
        Continue;
      Wanted := TList<String>.Create();
      Wanted.Add(Link.OwnColumn);
      Wanted.Add(Link.OtherColumn);
      Look(Link.Nested.Name, Link.Through, Wanted);
    end;
  end;
end;

constructor TDraftStatement.Create(const Sql, TableCreated: string);
begin
  Text := Sql;
  Creates := LowerCase(TableCreated);
  Needs := TList<String>.Create();
end;

constructor TSchemaTable.Create(const TableName: string);
begin
  Name := TableName;
  Columns := TList<TSchemaColumn>.Create();
  ForeignKeys := TList<TSchemaForeignKey>.Create();
end;

function TSchemaTable.ColumnNamed(const ColumnName: string): TSchemaColumn;
var
  Index: Int;
begin
  Result := nil;
  for Index := 0 to Columns.Count - 1 do
    if LowerCase(Columns[Index].Name) = LowerCase(ColumnName) then
      Result := Columns[Index];
end;

{ The same foreign key said from the two sides of a link is one. }
procedure TSchemaTable.Refer(const ColumnName, TargetTable, TargetColumn: string);
var
  Index, SameColumn: Int;
  Key: TSchemaForeignKey;
begin
  SameColumn := 0;
  for Index := 0 to ForeignKeys.Count - 1 do
    if LowerCase(ForeignKeys[Index].Column) = LowerCase(ColumnName) then
    begin
      if (LowerCase(ForeignKeys[Index].TargetTable) = LowerCase(TargetTable))
        and (LowerCase(ForeignKeys[Index].TargetColumn) = LowerCase(TargetColumn)) then
        Exit;
      SameColumn := SameColumn + 1;
    end;
  Key := TSchemaForeignKey.Create();
  Key.Column := ColumnName;
  Key.TargetTable := TargetTable;
  Key.TargetColumn := TargetColumn;
  Key.Name := 'fk_' + Name + '_' + ColumnName;
  { one column that points to two tables }
  if SameColumn > 0 then
    Key.Name := Key.Name + '_' + IntToStr(SameColumn + 1);
  Key.Apart := False;
  ForeignKeys.Add(Key);
end;

function TSchemaForeignKey.Text: string;
begin
  Result := 'constraint ' + Name + ' foreign key (' + Column + ') references ' + TargetTable + ' (' + TargetColumn + ')';
end;

function TSchemaColumn.TypeText(Dialect: TOrmDialect): string;
begin
  Result := PlainType;
  if IsText then
  begin
    Result := 'text';
    if MaxLength > 0 then
      Result := 'varchar(' + IntToStr(MaxLength) + ')'
    else if (Dialect = odMysql) and (IsKey or HoldsKey or Unique) then
      { MySQL wants a length for a text it indexes }
      Result := 'varchar(190)';
  end;
  if IsKey then
    Result := Result + ' primary key';
end;

{ The type of a column that is neither a text nor the key. }
function PlainTypeOf(Kind: TOrmKind; Dialect: TOrmDialect): string;
begin
  Result := 'text';
  case Kind of
    okInteger:
      if Dialect = odSqlite then
        Result := 'integer'
      else
        Result := 'bigint';
    okBoolean: Result := 'integer';
    okFloat:
      case Dialect of
        odPostgres: Result := 'double precision';
        odMysql: Result := 'double';
      else
        Result := 'real';
      end;
    okDate:
      if Dialect <> odSqlite then
        Result := 'date';
    okTime:
      if Dialect <> odSqlite then
        Result := 'time';
    okDateTime:
      case Dialect of
        odPostgres: Result := 'timestamp';
        odMysql: Result := 'datetime(3)';
      end;
    okInstant:
      case Dialect of
        odPostgres: Result := 'timestamp with time zone';
        odMysql: Result := 'datetime(3)';
      end;
  end;
end;

function SchemaColumnOf(Column: TOrmColumn; IsKey: Boolean; Dialect: TOrmDialect): TSchemaColumn;
begin
  Result := TSchemaColumn.Create();
  Result.Name := LowerCase(Column.Column);
  Result.IsKey := IsKey;
  Result.HoldsKey := False;
  Result.NotNull := Column.NotNull;
  { the key is unique by itself }
  Result.Unique := Column.Unique and not IsKey;
  Result.MaxLength := Column.MaxLength;
  Result.IsText := (Column.Prop.Kind = okText) or (Column.TrueText <> '');
  Result.PlainType := '';
  if Result.IsText then
    Exit;
  if not IsKey then
    Result.PlainType := PlainTypeOf(Column.Prop.Kind, Dialect)
  else
    case Dialect of
      odPostgres: Result.PlainType := 'bigserial';
      odMysql: Result.PlainType := 'bigint auto_increment';
    else
      Result.PlainType := 'integer';
    end;
end;

function OrmColumnType(Column: TOrmColumn; IsKey: Boolean; Dialect: TOrmDialect): string;
begin
  Result := SchemaColumnOf(Column, IsKey, Dialect).TypeText(Dialect);
end;

constructor TSchema.Create(ForDialect: TOrmDialect);
begin
  Dialect := ForDialect;
  Tables := TList<TSchemaTable>.Create();
  Middles := TList<TSchemaTable>.Create();
  Indexes := TList<TSchemaIndex>.Create();
end;

function TSchema.TableNamed(Among: TList<TSchemaTable>; const Name: string): TSchemaTable;
var
  Index: Int;
begin
  Result := nil;
  for Index := 0 to Among.Count - 1 do
    if LowerCase(Among[Index].Name) = LowerCase(Name) then
      Result := Among[Index];
end;

procedure TSchema.IndexOn(const TableName, ColumnName: string);
var
  Wanted: TSchemaIndex;
  Index: Int;
  Table: TSchemaTable;
  Column: TSchemaColumn;
begin
  Table := TableNamed(Tables, TableName);
  if Table <> nil then
  begin
    { the constraint already is an index }
    Column := Table.ColumnNamed(ColumnName);
    if (Column <> nil) and Column.Unique then
      Exit;
  end;
  Wanted := TSchemaIndex.Create();
  Wanted.Table := TableName;
  Wanted.Column := ColumnName;
  Wanted.Text := 'create index ix_' + TableName + '_' + ColumnName + ' on ' + TableName + ' (' + ColumnName + ')';
  for Index := 0 to Indexes.Count - 1 do
    if Indexes[Index].Text = Wanted.Text then
      Exit;
  Indexes.Add(Wanted);
end;

{ The tables in an order where the one a foreign key points to comes first; without foreign keys
  they stay as they were given. In a circle one table goes first all the same, and its foreign
  keys to those that come later are written apart (not on SQLite, which needs no order). }
procedure TSchema.PutInOrder;
var
  Waiting, Ordered: TList<TSchemaTable>;
  Seen: TList<Int>;
  Index, Chosen: Int;
  Key: TSchemaForeignKey;
  Target: TSchemaTable;

  { Where the first table that one waits for is among those still waiting; -1 if there is none. }
  function WaitsFor(Table: TSchemaTable): Int;
  var
    Each, Other: Int;
  begin
    Result := -1;
    for Each := 0 to Table.ForeignKeys.Count - 1 do
      for Other := 0 to Waiting.Count - 1 do
        if (Result < 0) and (Waiting[Other] <> Table)
          and (LowerCase(Waiting[Other].Name) = LowerCase(Table.ForeignKeys[Each].TargetTable)) then
          Result := Other;
  end;

begin
  Waiting := Tables;
  Ordered := TList<TSchemaTable>.Create();
  while Waiting.Count > 0 do
  begin
    Chosen := -1;
    for Index := 0 to Waiting.Count - 1 do
      if (Chosen < 0) and (WaitsFor(Waiting[Index]) < 0) then
        Chosen := Index;
    if Chosen < 0 then
    begin
      { from a table to the one it waits for, until one comes back: that one is in the circle }
      Seen := TList<Int>.Create();
      Chosen := 0;
      while Seen.IndexOf(Chosen) < 0 do
      begin
        Seen.Add(Chosen);
        Chosen := WaitsFor(Waiting[Chosen]);
      end;
      if Dialect <> odSqlite then
        for Index := 0 to Waiting[Chosen].ForeignKeys.Count - 1 do
        begin
          Key := Waiting[Chosen].ForeignKeys[Index];
          Target := TableNamed(Waiting, Key.TargetTable);
          if (Target <> nil) and (Target <> Waiting[Chosen]) then
            Key.Apart := True;
        end;
    end;
    Ordered.Add(Waiting[Chosen]);
    Waiting.Delete(Chosen);
  end;
  Tables := Ordered;
end;

function TSchema.CreateTable(Table: TSchemaTable): string;
var
  Index: Int;
  Column: TSchemaColumn;
  IsMiddle, WithForeignKeys: Boolean;
begin
  IsMiddle := Middles.IndexOf(Table) >= 0;
  Result := 'create table ' + Table.Name + ' (';
  for Index := 0 to Table.Columns.Count - 1 do
  begin
    Column := Table.Columns[Index];
    if Index > 0 then
      Result := Result + ', ';
    Result := Result + Column.Name + ' ' + Column.TypeText(Dialect);
    if Column.NotNull then
      Result := Result + ' not null';
    if Column.Unique then
      Result := Result + ' unique';
  end;
  if IsMiddle then
    Result := Result + ', primary key (' + Table.Columns[0].Name + ', ' + Table.Columns[1].Name + ')';
  WithForeignKeys := False;
  for Index := 0 to Table.ForeignKeys.Count - 1 do
    if not Table.ForeignKeys[Index].Apart then
    begin
      Result := Result + ', ' + Table.ForeignKeys[Index].Text();
      WithForeignKeys := True;
    end;
  Result := Result + ')';
  { a foreign key between two texts wants the same charset on the two sides }
  if (Dialect = odMysql) and (not IsMiddle or WithForeignKeys) then
    Result := Result + ' default charset=utf8mb4';
end;

{ The schema of the classes, put together and in order. }
function SchemaOf(TypeNames: TList<String>; Dialect: TOrmDialect): TSchema;
var
  Schema: TSchema;
  Plans: TList<TOrmPlan>;
  Index, Inner: Int;
  Described, RelatedClass: TOrmClass;
  Plan, Related: TOrmPlan;
  Table: TSchemaTable;
  Wanted, Existing: TSchemaColumn;
  Link: TOrmLink;

  { The table of a class as the schema writes it: on MySQL the name of a table can depend on the case. }
  function TableOf(Target: TOrmPlan): string;
  var
    Found: TSchemaTable;
  begin
    Result := Target.Table;
    Found := Schema.TableNamed(Schema.Tables, Target.Table);
    if Found <> nil then
      Result := Found.Name;
  end;

  { The length of the text key of a class: another class on the same table may have said it. }
  function KeyLength(Target: TOrmPlan): Int;
  var
    Found: TSchemaTable;
    Column: TSchemaColumn;
  begin
    Result := Target.Key.MaxLength;
    Found := Schema.TableNamed(Schema.Tables, Target.Table);
    if Found = nil then
      Exit;
    Column := Found.ColumnNamed(Target.Key.Column);
    if Column <> nil then
      Result := Column.MaxLength;
  end;

  { A column of the table in the middle: it holds the key of Target. }
  function MiddleColumn(const ColumnName: string; Target: TOrmPlan): TSchemaColumn;
  begin
    Result := TSchemaColumn.Create();
    Result.Name := ColumnName;
    Result.IsKey := False;
    Result.HoldsKey := True;
    Result.NotNull := True;
    Result.Unique := False;
    Result.IsText := Target.Key.Prop.Kind = okText;
    Result.MaxLength := KeyLength(Target);
    Result.PlainType := PlainTypeOf(okInteger, Dialect);
  end;

  { The column of a link in the table of a class: the type of the key it holds, an index, the
    foreign key if it is asked for. }
  procedure LinkColumn(Owner: TOrmPlan; const PropertyName: string; Target: TOrmPlan; WithForeignKey: Boolean);
  var
    Found: TSchemaTable;
    Column: TSchemaColumn;
  begin
    Found := Schema.TableNamed(Schema.Tables, Owner.Table);
    Column := Found.ColumnNamed(Owner.ColumnOf(PropertyName).Column);
    if Column.IsText then
    begin
      Column.HoldsKey := True;
      { its own length, if it has one }
      if Column.MaxLength = 0 then
        Column.MaxLength := KeyLength(Target);
    end;
    Schema.IndexOn(Owner.Table, Owner.ColumnOf(PropertyName).Column);
    if WithForeignKey then
      Found.Refer(Column.Name, TableOf(Target), LowerCase(Target.Key.Column));
  end;

begin
  Schema := TSchema.Create(Dialect);
  Result := Schema;
  Plans := TList<TOrmPlan>.Create();
  { the tables, with the columns of every class that lives there }
  for Index := 0 to TypeNames.Count - 1 do
  begin
    Described := OrmClassNamed(TypeNames[Index]);
    Plan := nil;
    if Described <> nil then
      Plan := OrmPlanOf(Described.NewObject());
    if Plan = nil then
      raise OrmFault('schema-not-entity', [TypeNames[Index]]);
    OrmCheckLinks(Plan);
    Plans.Add(Plan);
    Table := Schema.TableNamed(Schema.Tables, Plan.Table);
    if Table = nil then
    begin
      Table := TSchemaTable.Create(Plan.Table);
      Schema.Tables.Add(Table);
    end;
    for Inner := 0 to Plan.Columns.Count - 1 do
    begin
      { what is computed has no column }
      if Plan.Columns[Inner].Formula <> '' then
        Continue;
      Wanted := SchemaColumnOf(Plan.Columns[Inner], Plan.Columns[Inner] = Plan.Key, Dialect);
      Existing := Table.ColumnNamed(Wanted.Name);
      if Existing = nil then
      begin
        Table.Columns.Add(Wanted);
        Continue;
      end;
      if (Existing.PlainType <> Wanted.PlainType) or (Existing.IsText <> Wanted.IsText) or (Existing.IsKey <> Wanted.IsKey)
        or ((Existing.MaxLength > 0) and (Wanted.MaxLength > 0) and (Existing.MaxLength <> Wanted.MaxLength)) then
        raise OrmFault('schema-two-types', [Plan.Table, Plan.Columns[Inner].Column, Existing.TypeText(Dialect), Wanted.TypeText(Dialect)]);
      { what one of the classes says holds for the column }
      if Existing.MaxLength = 0 then
        Existing.MaxLength := Wanted.MaxLength;
      Existing.NotNull := Existing.NotNull or Wanted.NotNull;
      Existing.Unique := Existing.Unique or Wanted.Unique;
    end;
  end;
  { the links: an index on the column each goes through, a table for each many-to-many }
  for Index := 0 to Plans.Count - 1 do
  begin
    Plan := Plans[Index];
    for Inner := 0 to Plan.Links.Count - 1 do
    begin
      Link := Plan.Links[Inner];
      Related := RelatedPlan(Plan, Link, RelatedClass);
      if Link.Through <> '' then
      begin
        Table := Schema.TableNamed(Schema.Middles, Link.Through);
        if Table = nil then
        begin
          Table := TSchemaTable.Create(Link.Through);
          Table.Columns.Add(MiddleColumn(Link.OwnColumn, Plan));
          Table.Columns.Add(MiddleColumn(Link.OtherColumn, Related));
          Schema.Middles.Add(Table);
          Schema.IndexOn(Link.Through, Link.OtherColumn);
        end;
        if Link.ForeignKey then
        begin
          Table.Refer(Link.OwnColumn, TableOf(Plan), LowerCase(Plan.Key.Column));
          Table.Refer(Link.OtherColumn, TableOf(Related), LowerCase(Related.Key.Column));
        end;
      end
      else if not Link.IsList then
        LinkColumn(Plan, Link.By, Related, Link.ForeignKey)
      else if Schema.TableNamed(Schema.Tables, Related.Table) <> nil then
        { the column is in the table of the items: only if that table is created here }
        LinkColumn(Related, Link.By, Plan, Link.ForeignKey);
    end;
  end;
  Schema.PutInOrder();
end;

function OrmSchemaScript(TypeNames: TList<String>; Dialect: TOrmDialect): TList<String>;
var
  Schema: TSchema;
  Index, Inner: Int;
begin
  Result := TList<String>.Create();
  Schema := SchemaOf(TypeNames, Dialect);
  for Index := 0 to Schema.Tables.Count - 1 do
    Result.Add(Schema.CreateTable(Schema.Tables[Index]));
  for Index := 0 to Schema.Middles.Count - 1 do
    Result.Add(Schema.CreateTable(Schema.Middles[Index]));
  for Index := 0 to Schema.Tables.Count - 1 do
    for Inner := 0 to Schema.Tables[Index].ForeignKeys.Count - 1 do
      if Schema.Tables[Index].ForeignKeys[Inner].Apart then
        Result.Add('alter table ' + Schema.Tables[Index].Name + ' add ' + Schema.Tables[Index].ForeignKeys[Inner].Text());
  for Index := 0 to Schema.Indexes.Count - 1 do
    Result.Add(Schema.Indexes[Index].Text);
end;

function OrmSchemaDraft(Db: TOrmDatabase; TypeNames: TList<String>): TList<String>;
var
  Gaps: TList<TOrmSchemaGap>;
  Gap: TOrmSchemaGap;
  Index, Inner: Int;
  Together, Indexes: TList<String>;
  Statements: TList<TDraftStatement>;
  Described: TOrmClass;
  Schema: TSchema;
  Table: TSchemaTable;

  function Draft(const Sql, TableCreated: string): TDraftStatement;
  var
    Each: Int;
  begin
    for Each := 0 to Statements.Count - 1 do
      if Statements[Each].Text = Sql then
        Exit(Statements[Each]);
    Result := TDraftStatement.Create(Sql, TableCreated);
    Statements.Add(Result);
  end;

  procedure IndexesOn(const ColumnName: string);
  var
    Each: Int;
  begin
    for Each := 0 to Schema.Indexes.Count - 1 do
      if (LowerCase(Schema.Indexes[Each].Table) = LowerCase(Table.Name))
        and ((ColumnName = '') or (LowerCase(Schema.Indexes[Each].Column) = LowerCase(ColumnName)))
        and (Indexes.IndexOf(Schema.Indexes[Each].Text) < 0) then
        Indexes.Add(Schema.Indexes[Each].Text);
  end;

  { A statement waits for the tables it names; SQLite accepts a table that is not there yet. }
  procedure WaitFor(Statement: TDraftStatement; Key: TSchemaForeignKey);
  begin
    if Schema.Dialect <> odSqlite then
      Statement.Needs.Add(LowerCase(Key.TargetTable));
  end;

  procedure MissingTable;
  var
    Each: Int;
    Created, Added: TDraftStatement;
  begin
    Created := Draft(Schema.CreateTable(Table), Table.Name);
    for Each := 0 to Table.ForeignKeys.Count - 1 do
      if Table.ForeignKeys[Each].Apart then
      begin
        Added := Draft('alter table ' + Table.Name + ' add ' + Table.ForeignKeys[Each].Text(), '');
        Added.Needs.Add(LowerCase(Table.Name));
        WaitFor(Added, Table.ForeignKeys[Each]);
      end
      else
        WaitFor(Created, Table.ForeignKeys[Each]);
    IndexesOn('');
  end;

  procedure MissingColumn(const ColumnName: string; InTheMiddle: Boolean);
  var
    Column: TSchemaColumn;
    Key: TSchemaForeignKey;
    Each: Int;
    Sql, Later: string;
    Added: TDraftStatement;
  begin
    Column := Table.ColumnNamed(ColumnName);
    Sql := 'alter table ' + Table.Name + ' add column ' + LowerCase(ColumnName) + ' ' + Column.TypeText(Schema.Dialect);
    if Column.Unique then
    begin
      if Schema.Dialect <> odSqlite then
        Sql := Sql + ' unique'
      else
      begin
        Later := 'create unique index ux_' + Table.Name + '_' + Column.Name + ' on ' + Table.Name + ' (' + Column.Name + ')';
        if Indexes.IndexOf(Later) < 0 then
          Indexes.Add(Later);
      end;
    end;
    for Each := 0 to Table.ForeignKeys.Count - 1 do
    begin
      Key := Table.ForeignKeys[Each];
      if LowerCase(Key.Column) <> LowerCase(ColumnName) then
        Continue;
      if Schema.Dialect = odSqlite then
        Sql := Sql + ' constraint ' + Key.Name + ' references ' + Key.TargetTable + ' (' + Key.TargetColumn + ')'
      else
        Sql := Sql + ', add ' + Key.Text();
    end;
    { the two columns of a table in the middle are its key: that is for who reads the draft }
    if Column.NotNull and not Column.IsKey and not InTheMiddle then
    begin
      case Schema.Dialect of
        odPostgres:
          Later := 'once every row has a value: alter table ' + Table.Name + ' alter column ' + Column.Name + ' set not null';
        odMysql:
          Later := 'once every row has a value: alter table ' + Table.Name + ' modify column ' + Column.Name + ' '
            + Column.TypeText(Schema.Dialect) + ' not null';
      else
        Later := 'SQLite cannot add that to a table that is there, the table must be made again';
      end;
      Sql := '-- ' + Table.Name + '.' + Column.Name + ' is «not null» in the mapping: ' + Later + #10 + Sql;
    end;
    Added := Draft(Sql, '');
    for Each := 0 to Table.ForeignKeys.Count - 1 do
      if LowerCase(Table.ForeignKeys[Each].Column) = LowerCase(ColumnName) then
        WaitFor(Added, Table.ForeignKeys[Each]);
    IndexesOn(ColumnName);
  end;

  { True if a table that Statement names is created by a statement that is still to be written. }
  function MustWait(Statement: TDraftStatement): Boolean;
  var
    Each: Int;
  begin
    Result := False;
    for Each := 0 to Statements.Count - 1 do
      if (Statements[Each] <> Statement) and (Statements[Each].Creates <> '')
        and (Statement.Needs.IndexOf(Statements[Each].Creates) >= 0) then
        Result := True;
  end;

begin
  Result := TList<String>.Create();
  Indexes := TList<String>.Create();
  Statements := TList<TDraftStatement>.Create();
  Gaps := OrmSchemaGaps(Db, TypeNames);
  for Index := 0 to Gaps.Count - 1 do
  begin
    Gap := Gaps[Index];
    { the whole schema of the classes that live in the same database: what is missing is taken from there }
    Together := TList<String>.Create();
    for Inner := 0 to TypeNames.Count - 1 do
    begin
      Described := OrmClassNamed(TypeNames[Inner]);
      if LowerCase(OrmPlanOf(Described.NewObject()).Database) = LowerCase(Gap.Database) then
        Together.Add(TypeNames[Inner]);
    end;
    Schema := SchemaOf(Together, Db.Dialect(Gap.Database));
    if Gap.LinkName <> '' then
      Table := Schema.TableNamed(Schema.Middles, Gap.Table)
    else
      Table := Schema.TableNamed(Schema.Tables, Gap.Table);
    if Gap.Columns.Count = 0 then
      MissingTable()
    else
      for Inner := 0 to Gap.Columns.Count - 1 do
        MissingColumn(Gap.Columns[Inner], Gap.LinkName <> '');
  end;
  { in the order of the gaps, but a foreign key after the table it points to }
  while Statements.Count > 0 do
  begin
    Inner := 0;
    for Index := Statements.Count - 1 downto 0 do
      if not MustWait(Statements[Index]) then
        Inner := Index;
    Result.Add(Statements[Inner].Text);
    Statements.Delete(Inner);
  end;
  for Index := 0 to Indexes.Count - 1 do
    Result.Add(Indexes[Index]);
end;

end.
