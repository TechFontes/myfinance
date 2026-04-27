-- AlterTable
ALTER TABLE `Account` ADD COLUMN `externalId` VARCHAR(191) NULL;

-- AlterTable
ALTER TABLE `CreditCard` ADD COLUMN `externalId` VARCHAR(191) NULL;

-- AlterTable
ALTER TABLE `Transaction` ADD COLUMN `externalId` VARCHAR(191) NULL;

-- CreateIndex
CREATE UNIQUE INDEX `Account_externalId_key` ON `Account`(`externalId`);

-- CreateIndex
CREATE UNIQUE INDEX `CreditCard_externalId_key` ON `CreditCard`(`externalId`);

-- CreateIndex
CREATE UNIQUE INDEX `Transaction_externalId_key` ON `Transaction`(`externalId`);
