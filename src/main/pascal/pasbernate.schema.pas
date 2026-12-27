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

constructor TSchemaTable.Create(const TableName: string);
begin
  Name := TableName;
  Columns := TList<String>.Create();
  Types := TList<String>.Create();
end;

function OrmColumnType(Column: TOrmColumn; IsKey: Boolean; Dialect: TOrmDialect): string;
begin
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
          Middles.Add(Table);
          IndexOn(Link.Through, Link.OtherColumn);
        end;
      end
      else if not Link.IsList then
        IndexOn(Plan.Table, Plan.ColumnOf(Link.By).Column)
      else if TableNamed(Tables, Related.Table) <> nil then
        { the column is in the table of the items: indexed only if that table is created here }
        IndexOn(Related.Table, Related.ColumnOf(Link.By).Column);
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
    Result.Add('create table ' + Table.Name + ' (' + Table.Columns[0] + ' ' + LinkType + ' not null, ' + Table.Columns[1] + ' '
      + LinkType + ' not null, primary key (' + Table.Columns[0] + ', ' + Table.Columns[1] + '))');
  end;
  for Index := 0 to Indexes.Count - 1 do
    Result.Add(Indexes[Index]);
end;

end.
