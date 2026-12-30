{ Classes for the tests of the generator: a publisher and its magazines, written as a program
  would write them. shelfdescriptors.pas is what the generator writes from this file:

      tools/descriptors/target/pasbernate-descriptors --unit=shelfdescriptors --output=src/test/pascal/shelfdescriptors.pas \
        src/test/pascal/shelf.pas }
unit shelf;

interface

uses
  SysUtils, Generics.Collections, DateUtils, pasbernate.mapping, pasbernate.meta;

type
  TMagazine = class;

  { How often a magazine comes out: stored by its number. }
  TFrequency = (fqUnknown, fqWeekly, fqMonthly, fqYearly);

  { Where a magazine stands: stored by its name, which is also what a reader sees. }
  TMagazineState = enum
    msDraft = ('draft'),
    msOnSale = ('on sale'),
    msClosed = ('closed')
  end;

  { A converter: grams in the class, kilograms in the table. }
  TGramsAsKilograms = class(TOrmConverter)
  public
    function ColumnKind: TOrmKind; override;
    function ToColumn(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue; override;
    function ToProperty(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue; override;
  end;

  { What every row has. }
  TStored = class
  public
    Id: Int64;
  end;

  TPublisher = class(TStored)
  private
    FName: string;
    FSecret: Int;
    function GetInitial: string;
  public
    Founded: TDate;
    Magazines: TList<TMagazine>;
    { not a column: its type cannot be stored }
    Tags: TList<String>;
    constructor Create;
    procedure Mapping(Into: TOrmMapping);
    property Name: string read FName write FName;
    { read-only: computed, no column }
    property Initial: string read GetInitial;
  end;

  TMagazine = class(TStored)
  private
    FIssues: Int;
  public
    PublisherId: Int64;
    Title: string;
    Price: Float64;
    Monthly: Boolean;
    State: TMagazineState;
    Frequency: TFrequency;
    WeightGrams: Int64;
    Publisher: TPublisher;
    procedure Mapping(Into: TOrmMapping); virtual;
  published
    property Issues: Int read FIssues write FIssues;
  end;

  { No Mapping method: not described, unless the generator is told «all». }
  TNote = class
  public
    Text: string;
  end;

implementation

constructor TPublisher.Create;
begin
  Magazines := TList<TMagazine>.Create();
  Tags := TList<String>.Create();
end;

function TPublisher.GetInitial: string;
begin
  Result := Copy(FName, 0, 1);
end;

procedure TPublisher.Mapping(Into: TOrmMapping);
begin
  Into.Table('pb_publishers');
  Into.Database('main');
  Into.Children('Magazines', 'PublisherId', 'Title');
  Into.Cascade('Magazines', 'all');
  Into.DeleteOrphans('Magazines');
end;

procedure TMagazine.Mapping(Into: TOrmMapping);
begin
  Into.Table('pb_magazines');
  Into.Database('main');
  Into.Reference('Publisher', 'PublisherId');
  Into.EnumByNumber('Frequency');
  Into.Convert('WeightGrams', TGramsAsKilograms.Create());
end;

function TGramsAsKilograms.ColumnKind: TOrmKind;
begin
  Result := okFloat;
end;

function TGramsAsKilograms.ToColumn(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue;
begin
  Result := OrmFloat(Value.IntValue / 1000.0);
end;

function TGramsAsKilograms.ToProperty(Declared: TOrmProperty; const Value: TOrmValue): TOrmValue;
begin
  Result := OrmInteger(Round(Value.FloatValue * 1000.0));
end;

end.
