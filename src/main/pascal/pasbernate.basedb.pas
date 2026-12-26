{ The port to the database over basedb: named connections, one statement at a time, transactions
  that let the entity session write before the commit and forget after a rollback.

    Database := TOrmBasedb.Create();
    Database.Add('main', TDbConnection.Create('main', Target, 0, 2000));
    Authors := TAuthorDao.Create(Database);
    Database.Transact('main', @Work);     // Flush, then commit; an exception rolls back

  One TOrmBasedb is one unit of work (Hibernate's Session with its JDBC connection): it is not
  shared between threads, and the entity session attached to it lives as long as it does. }
unit pasbernate.basedb;

interface

uses
  SysUtils, Generics.Collections, DateUtils, basedb.target, basedb.sqlite, basedb.postgres, basedb.mysql,
  basedb.connection, pasbernate.faults, pasbernate.meta, pasbernate.core;

type
  { An error coming from the database, whatever the engine. }
  EOrmData = class(Exception);
  { A key or a unique value that is already there. }
  EOrmDuplicateKey = class(EOrmData);
  { The row is not there (Load, Require, a Flush on a row that has gone). }
  EOrmNotFound = class(EOrmData);
  { the row has a version, and it is no longer the one the object read }
  EOrmStale = class(EOrmData);

  TOrmWork = procedure of object;

  TOrmBasedb = class(TOrmDatabase)
  private
    FConnections: TOrderedDictionary<string, TDbConnection>;
    FStatement: TDbStatement;
    FStarted, FHasRow: Boolean;
    FAttached: TObject;
    procedure NeedStatement;
    procedure Start;
  public
    constructor Create;
    { A connection under the name the mappings use (Mapping.Database), case-insensitive. The
      host opens it and closes it. }
    procedure Add(const Name: string; Connection: TDbConnection);
    { An EOrmData if there is no connection with that name. }
    function Connection(const Name: string): TDbConnection;
    procedure BeginTransaction(const Database: string);
    { The entity session writes what changed on that database (Flush), then the commit. }
    procedure Commit(const Database: string);
    { The rollback, then the entity session forgets every object: what they hold may no longer
      be what the database holds. }
    procedure Rollback(const Database: string);
    { Work inside a transaction: commit at the end, rollback if it raises (the exception goes on,
      a database one as EOrmData). }
    procedure Transact(const Database: string; Work: TOrmWork);
    { Closes the open statement. The connections stay open: they are the host's. }
    procedure Close;
    procedure Prepare(const Database, Sql: string); override;
    procedure ParamInteger(const Name: string; Value: Int64); override;
    procedure ParamFloat(const Name: string; Value: Float64); override;
    procedure ParamBoolean(const Name: string; Value: Boolean); override;
    procedure ParamText(const Name, Value: string); override;
    procedure ParamNull(const Name: string); override;
    { A date never assigned (year 0) is sent as NULL: it is what reading a NULL gives back. }
    procedure ParamDate(const Name: string; const Value: TDate); override;
    procedure ParamTime(const Name: string; const Value: TTime); override;
    procedure ParamDateTime(const Name: string; const Value: TDateTime); override;
    procedure ParamInstant(const Name: string; const Value: TInstant); override;
    function Execute: Int; override;
    function EOF: Boolean; override;
    procedure Next; override;
    function FieldInt(const Column: string): Int64; override;
    function Read(const Column: string; Kind: TOrmKind; out Value: TOrmValue): Boolean; override;
    function LastId(const Database: string): Int64; override;
    function InTransaction(const Database: string): Boolean; override;
    function Dialect(const Database: string): TOrmDialect; override;
    procedure Translate(E: Exception); override;
    procedure NotFound(const Text: string); override;
    procedure Stale(const Text: string); override;
    function Attached: TObject; override;
    procedure Attach(Value: TObject); override;
  end;

{ True if the message of a database error is that of a violated uniqueness. }
function OrmIsDuplicateKey(const Message: string): Boolean;

implementation

function OrmIsDuplicateKey(const Message: string): Boolean;
var
  Lower: string;
begin
  Lower := LowerCase(Message);
  Result := (Pos('unique constraint', Lower) >= 0) or (Pos('duplicate key', Lower) >= 0)
    or (Pos('duplicate entry', Lower) >= 0) or (Pos('primary key must be unique', Lower) >= 0);
end;

constructor TOrmBasedb.Create;
begin
  FConnections := TOrderedDictionary<string, TDbConnection>.Create();
end;

procedure TOrmBasedb.Add(const Name: string; Connection: TDbConnection);
begin
  FConnections[LowerCase(Name)] := Connection;
end;

function TOrmBasedb.Connection(const Name: string): TDbConnection;
begin
  Result := nil;
  if not FConnections.TryGetValue(LowerCase(Name), Result) then
    raise EOrmData.Create(OrmFaultText('no-connection', [Name]));
end;

procedure TOrmBasedb.BeginTransaction(const Database: string);
begin
  Connection(Database).BeginTransaction();
end;

procedure TOrmBasedb.Commit(const Database: string);
begin
  if FAttached <> nil then
    TOrmIdentityMap(FAttached).BeforeCommit(Self, Database);
  Close();
  Connection(Database).Commit();
end;

procedure TOrmBasedb.Rollback(const Database: string);
begin
  Close();
  Connection(Database).Rollback();
  if FAttached <> nil then
    TOrmIdentityMap(FAttached).AfterRollback(Database);
end;

procedure TOrmBasedb.Transact(const Database: string; Work: TOrmWork);
begin
  try
    BeginTransaction(Database);
    try
      Work();
      Commit(Database);
    except
      try
        Rollback(Database);
      except
        { the error to show is the first one, not the rollback's }
      end;
      raise;
    end;
  except
    on E: Exception do
    begin
      Translate(E);
      raise;
    end;
  end;
end;

procedure TOrmBasedb.Close;
begin
  if FStatement <> nil then
  begin
    FStatement.Close();
    FStatement := nil;
  end;
  FStarted := False;
  FHasRow := False;
end;

procedure TOrmBasedb.Prepare(const Database, Sql: string);
begin
  Close();
  FStatement := Connection(Database).Prepare(Sql);
end;

procedure TOrmBasedb.NeedStatement;
begin
  if FStatement = nil then
    raise EOrmData.Create(OrmFaultText('no-statement', ['']));
end;

procedure TOrmBasedb.Start;
begin
  NeedStatement();
  if not FStarted then
  begin
    FStarted := True;
    FHasRow := FStatement.Next();
  end;
end;

procedure TOrmBasedb.ParamInteger(const Name: string; Value: Int64);
begin
  NeedStatement();
  FStatement.BindInteger(Name, Value);
end;

procedure TOrmBasedb.ParamFloat(const Name: string; Value: Float64);
begin
  NeedStatement();
  FStatement.BindFloat(Name, Value);
end;

procedure TOrmBasedb.ParamBoolean(const Name: string; Value: Boolean);
begin
  NeedStatement();
  FStatement.BindBoolean(Name, Value);
end;

procedure TOrmBasedb.ParamText(const Name, Value: string);
begin
  NeedStatement();
  FStatement.BindText(Name, Value);
end;

procedure TOrmBasedb.ParamNull(const Name: string);
begin
  NeedStatement();
  FStatement.BindNull(Name);
end;

procedure TOrmBasedb.ParamDate(const Name: string; const Value: TDate);
begin
  NeedStatement();
  if (Value.Year = 0) and (Value.Month = 0) and (Value.Day = 0) then
    FStatement.BindNull(Name)
  else
    FStatement.BindDate(Name, Value);
end;

procedure TOrmBasedb.ParamTime(const Name: string; const Value: TTime);
begin
  NeedStatement();
  FStatement.BindTime(Name, Value);
end;

procedure TOrmBasedb.ParamDateTime(const Name: string; const Value: TDateTime);
begin
  NeedStatement();
  if (Value.Date.Year = 0) and (Value.Date.Month = 0) and (Value.Date.Day = 0) then
    FStatement.BindNull(Name)
  else
    FStatement.BindDateTime(Name, Value);
end;

procedure TOrmBasedb.ParamInstant(const Name: string; const Value: TInstant);
begin
  NeedStatement();
  FStatement.BindInstant(Name, Value);
end;

function TOrmBasedb.Execute: Int;
begin
  NeedStatement();
  Result := FStatement.Execute();
  FStatement := nil;
  FStarted := False;
  FHasRow := False;
end;

function TOrmBasedb.EOF: Boolean;
begin
  Start();
  Result := not FHasRow;
end;

procedure TOrmBasedb.Next;
begin
  Start();
  if FHasRow then
    FHasRow := FStatement.Next();
end;

function TOrmBasedb.FieldInt(const Column: string): Int64;
begin
  Start();
  Result := FStatement.IntegerOf(Column);
end;

function TOrmBasedb.Read(const Column: string; Kind: TOrmKind; out Value: TOrmValue): Boolean;
begin
  Result := False;
  Value := OrmText('');
  Start();
  if FStatement.IsNullOf(Column) then
    Exit;
  case Kind of
    okInteger: Value := OrmInteger(FStatement.IntegerOf(Column));
    okBoolean: Value := OrmBoolean(FStatement.IntegerOf(Column) <> 0);
    okFloat: Value := OrmFloat(FStatement.FloatOf(Column));
    okText: Value := OrmText(FStatement.TextOf(Column));
    okDate: Value := OrmDate(FStatement.DateOf(Column));
    okTime: Value := OrmTime(FStatement.TimeOf(Column));
    okDateTime: Value := OrmDateTime(FStatement.DateTimeOf(Column));
    okInstant: Value := OrmInstant(FStatement.InstantOf(Column));
  else
    Exit;
  end;
  Result := True;
end;

function TOrmBasedb.LastId(const Database: string): Int64;
begin
  Result := Connection(Database).LastId();
end;

function TOrmBasedb.InTransaction(const Database: string): Boolean;
begin
  Result := Connection(Database).InTransaction;
end;

function TOrmBasedb.Dialect(const Database: string): TOrmDialect;
begin
  case Connection(Database).Kind of
    dkPostgres: Result := odPostgres;
    dkMysql: Result := odMysql;
  else
    Result := odSqlite;
  end;
end;

procedure TOrmBasedb.Translate(E: Exception);
var
  Duplicate: Boolean;
begin
  if (E is EOrmData) or (E is EOrmMapping) then
    Exit;
  if not ((E is EDbError) or (E is EDbUsage) or (E is ESqlite) or (E is EPostgres) or (E is EMysql)) then
    Exit;
  { first the engine's code (PostgreSQL 23505, MySQL 1062), then the text (SQLite) }
  Duplicate := (PgSqlState(E.Message) = '23505') or (MysqlErrorCode(E.Message) = 1062) or OrmIsDuplicateKey(E.Message);
  if (E is EDbError) and ((EDbError(E).SqlState = '23505') or (EDbError(E).NativeCode = 1062)) then
    Duplicate := True;
  if Duplicate then
    raise EOrmDuplicateKey.Create(E.Message)
  else
    raise EOrmData.Create(E.Message);
end;

procedure TOrmBasedb.Stale(const Text: string);
begin
  raise EOrmStale.Create(Text);
end;

procedure TOrmBasedb.NotFound(const Text: string);
begin
  raise EOrmNotFound.Create(Text);
end;

function TOrmBasedb.Attached: TObject;
begin
  Result := FAttached;
end;

procedure TOrmBasedb.Attach(Value: TObject);
begin
  FAttached := Value;
end;

end.
