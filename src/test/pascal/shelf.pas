{ Classes for the tests of the generator: a publisher and its magazines, written as a program
  would write them. shelf.orm.pas is what the generator writes from this file:

      tools/descriptors/target/pasbernate-descriptors --unit=shelf.orm --output=src/test/pascal/shelf.orm.pas \
        src/test/pascal/shelf.pas }
unit shelf;

interface

uses
  SysUtils, Generics.Collections, DateUtils, pasbernate.mapping;

type
  TMagazine = class;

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
end;

end.
