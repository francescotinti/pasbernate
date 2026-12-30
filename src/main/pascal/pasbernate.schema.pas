{ The schema from the classes: the statements that create the tables of the mapped classes, in the
  manner of Hibernate's SchemaExport (hbm2ddl). It only writes the statements: running them, and
  when, is the host's choice (a first installation, a test database, the draft of a migration).

    Script := OrmSchemaScript(Names, odPostgres);    // Names: 'TAuthor', 'TBook'
    for Index := 0 to Script.Count - 1 do Connection.Exec(Script[Index]);

  What it writes: a table per mapped table (two classes on the same table give one table with the
  columns of both), the key as the column the database fills (integer primary key, bigserial,
  auto_increment), the table in the middle of every many-to-many link with its two columns as the
  key, an index on every column a link goes through. What it does not write: lengths, unique and
  not null constraints, defaults, foreign keys: the mapping does not know them. Every column but
  the key accepts NULL, as in Hibernate when nothing is said.

  The types:
    integer          integer | bigint | bigint                    (SQLite | PostgreSQL | MySQL)
    Boolean          integer | integer | integer                  (text if it is stored as two texts)
    number           real | double precision | double
    text             text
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
  is missing. }
function OrmSchemaDraft(Db: TOrmDatabase; TypeNames: TList<String>): TList<String>;
{ The type of a column in that kind of database. }
function OrmColumnType(Column: TOrmColumn; IsKey: Boolean; Dialect: TOrmDialect): string;
{ The statements, in the order to run them: the tables of the classes, the tables in the middle,
  the indexes. An error (EOrmMapping) if a class is not described or not mapped, if a mapping does
  not hold, or if two classes give the same column of the same table two different types. }
function OrmSchemaScript(TypeNames: TList<String>; Dialect: TOrmDialect): TList<String>;

implementation

type
  { A table being put together: its columns in order, each with its type. }
  TSchemaTable = class
  public
    Name: string;
    Columns, Types: TList<String>;
    constructor Create(const TableName: string);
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

function OrmSchemaDraft(Db: TOrmDatabase; TypeNames: TList<String>): TList<String>;
var
  Gaps: TList<TOrmSchemaGap>;
  Gap: TOrmSchemaGap;
  Index, Inner, Each: Int;
  Dialect: TOrmDialect;
  Together, Whole, Indexes: TList<String>;
  Described: TOrmClass;
  Wanted: string;

  procedure Once(Into: TList<String>; const Statement: string);
  begin
    if Into.IndexOf(Statement) < 0 then
      Into.Add(Statement);
  end;

begin
  Result := TList<String>.Create();
  Indexes := TList<String>.Create();
  Gaps := OrmSchemaGaps(Db, TypeNames);
  for Index := 0 to Gaps.Count - 1 do
  begin
    Gap := Gaps[Index];
    Dialect := Db.Dialect(Gap.Database);
    { the whole script of the classes that live in the same database: what is missing is taken from there }
    Together := TList<String>.Create();
    for Inner := 0 to TypeNames.Count - 1 do
    begin
      Described := OrmClassNamed(TypeNames[Inner]);
      if LowerCase(OrmPlanOf(Described.NewObject()).Database) = LowerCase(Gap.Database) then
        Together.Add(TypeNames[Inner]);
    end;
    Whole := OrmSchemaScript(Together, Dialect);
    if Gap.Columns.Count = 0 then
    begin
      for Inner := 0 to Whole.Count - 1 do
        if Pos('create table ' + Gap.Table + ' (', Whole[Inner]) = 0 then
          Once(Result, Whole[Inner])
        else if (Pos('create index ', Whole[Inner]) = 0) and (Pos(' on ' + Gap.Table + ' (', Whole[Inner]) > 0) then
          Once(Indexes, Whole[Inner]);
      Continue;
    end;
    for Inner := 0 to Gap.Columns.Count - 1 do
    begin
      Wanted := 'bigint';
      if Dialect = odSqlite then
        Wanted := 'integer';
      if Gap.LinkName = '' then
        for Each := 0 to Gap.Plan.Columns.Count - 1 do
          if Gap.Plan.Columns[Each].Column = Gap.Columns[Inner] then
            Wanted := OrmColumnType(Gap.Plan.Columns[Each], Gap.Plan.Columns[Each] = Gap.Plan.Key, Dialect);
      Once(Result, 'alter table ' + Gap.Table + ' add column ' + LowerCase(Gap.Columns[Inner]) + ' ' + Wanted);
      Wanted := 'create index ix_' + Gap.Table + '_' + Gap.Columns[Inner] + ' on ' + Gap.Table + ' (' + Gap.Columns[Inner] + ')';
      if Whole.IndexOf(Wanted) >= 0 then
        Once(Indexes, Wanted);
    end;
  end;
  for Index := 0 to Indexes.Count - 1 do
    Result.Add(Indexes[Index]);
end;

constructor TSchemaTable.Create(const TableName: string);
begin
  Name := TableName;
  Columns := TList<String>.Create();
  Types := TList<String>.Create();
end;

function OrmColumnType(Column: TOrmColumn; IsKey: Boolean; Dialect: TOrmDialect): string;
begin
  if IsKey and (Column.Prop.Kind = okText) then
  begin
    { a key the program gives; MySQL wants a length for a text that is a key }
    if Dialect = odMysql then
      Exit('varchar(190) primary key');
    Exit('text primary key');
  end;
  if IsKey then
  begin
    case Dialect of
      odPostgres: Exit('bigserial primary key');
      odMysql: Exit('bigint auto_increment primary key');
    else
      Exit('integer primary key');
    end;
  end;
  if Column.TrueText <> '' then
    Exit('text');
  Result := 'text';
  case Column.Prop.Kind of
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

function OrmSchemaScript(TypeNames: TList<String>; Dialect: TOrmDialect): TList<String>;
var
  Tables, Middles: TList<TSchemaTable>;
  Indexes: TList<String>;
  Plans: TList<TOrmPlan>;
  Index, Inner, Position: Int;
  Described, RelatedClass: TOrmClass;
  Plan, Related: TOrmPlan;
  Table: TSchemaTable;
  Column: TOrmColumn;
  Link: TOrmLink;
  ColumnType, Statement, LinkType: string;

  function TableNamed(Among: TList<TSchemaTable>; const Name: string): TSchemaTable;
  var
    Each: Int;
  begin
    Result := nil;
    for Each := 0 to Among.Count - 1 do
      if LowerCase(Among[Each].Name) = LowerCase(Name) then
        Result := Among[Each];
  end;

  procedure IndexOn(const TableName, ColumnName: string);
  var
    Wanted: string;
  begin
    Wanted := 'create index ix_' + TableName + '_' + ColumnName + ' on ' + TableName + ' (' + ColumnName + ')';
    if Indexes.IndexOf(Wanted) < 0 then
      Indexes.Add(Wanted);
  end;

  { The type of a column that holds the key of Key's class. }
  function KeyLinkType(Key: TOrmColumn): string;
  begin
    if Key.Prop.Kind <> okText then
      Exit(LinkType);
    if Dialect = odMysql then
      Exit('varchar(190)');
    Result := 'text';
  end;

  { A text column that holds a key is indexed: MySQL wants a length for it. }
  procedure KeyLinkColumn(const TableName, ColumnName: string; Key: TOrmColumn);
  var
    Found: TSchemaTable;
    Position: Int;
  begin
    Found := TableNamed(Tables, TableName);
    if (Found = nil) or (Key.Prop.Kind <> okText) then
      Exit;
    Position := Found.Columns.IndexOf(LowerCase(ColumnName));
    if Position >= 0 then
      Found.Types[Position] := KeyLinkType(Key);
  end;

begin
  Result := TList<String>.Create();
  Tables := TList<TSchemaTable>.Create();
  Middles := TList<TSchemaTable>.Create();
  Indexes := TList<String>.Create();
  Plans := TList<TOrmPlan>.Create();
  if Dialect = odSqlite then
    LinkType := 'integer'
  else
    LinkType := 'bigint';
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
    Table := TableNamed(Tables, Plan.Table);
    if Table = nil then
    begin
      Table := TSchemaTable.Create(Plan.Table);
      Tables.Add(Table);
    end;
    for Inner := 0 to Plan.Columns.Count - 1 do
    begin
      Column := Plan.Columns[Inner];
      { what is computed has no column }
      if Column.Formula <> '' then
        Continue;
      ColumnType := OrmColumnType(Column, Column = Plan.Key, Dialect);
      Position := Table.Columns.IndexOf(LowerCase(Column.Column));
      if Position < 0 then
      begin
        Table.Columns.Add(LowerCase(Column.Column));
        Table.Types.Add(ColumnType);
      end
      else if Table.Types[Position] <> ColumnType then
        raise OrmFault('schema-two-types', [Plan.Table, Column.Column, Table.Types[Position], ColumnType]);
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
        if TableNamed(Middles, Link.Through) = nil then
        begin
          Table := TSchemaTable.Create(Link.Through);
          Table.Columns.Add(Link.OwnColumn);
          Table.Columns.Add(Link.OtherColumn);
          Table.Types.Add(KeyLinkType(Plan.Key));
          Table.Types.Add(KeyLinkType(Related.Key));
          Middles.Add(Table);
          IndexOn(Link.Through, Link.OtherColumn);
        end;
      end
      else if not Link.IsList then
      begin
        KeyLinkColumn(Plan.Table, Plan.ColumnOf(Link.By).Column, Related.Key);
        IndexOn(Plan.Table, Plan.ColumnOf(Link.By).Column);
      end
      else if TableNamed(Tables, Related.Table) <> nil then
      begin
        { the column is in the table of the items: indexed only if that table is created here }
        KeyLinkColumn(Related.Table, Related.ColumnOf(Link.By).Column, Plan.Key);
        IndexOn(Related.Table, Related.ColumnOf(Link.By).Column);
      end;
    end;
  end;
  for Index := 0 to Tables.Count - 1 do
  begin
    Table := Tables[Index];
    Statement := 'create table ' + Table.Name + ' (';
    for Inner := 0 to Table.Columns.Count - 1 do
    begin
      if Inner > 0 then
        Statement := Statement + ', ';
      Statement := Statement + Table.Columns[Inner] + ' ' + Table.Types[Inner];
    end;
    Statement := Statement + ')';
    if Dialect = odMysql then
      Statement := Statement + ' default charset=utf8mb4';
    Result.Add(Statement);
  end;
  for Index := 0 to Middles.Count - 1 do
  begin
    Table := Middles[Index];
    Result.Add('create table ' + Table.Name + ' (' + Table.Columns[0] + ' ' + Table.Types[0] + ' not null, ' + Table.Columns[1] + ' '
      + Table.Types[1] + ' not null, primary key (' + Table.Columns[0] + ', ' + Table.Columns[1] + '))');
  end;
  for Index := 0 to Indexes.Count - 1 do
    Result.Add(Indexes[Index]);
end;

end.
