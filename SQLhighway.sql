CREATE DATABASE HighwayRacerDB;
GO

USE HighwayRacerDB;
GO

CREATE TABLE RunStats (
    RunID INT IDENTITY(1,1) PRIMARY KEY,
    DistanceMeters INT NOT NULL,
    SpeedKmh INT NOT NULL,
    ZoneName NVARCHAR(60) NOT NULL,
    PlayedAt DATETIME DEFAULT GETDATE()
);
GO

SELECT * FROM HighwayRacerDB.dbo.RunStats;