import { prisma } from "../lib/db";
import { hashPassword } from "../services/auth.service";

async function main() {
  const newPassword = process.env.NEW_PASSWORD || "";
  const targetUsername = (process.env.ADMIN_USERNAME || "").trim();

  if (newPassword.length < 6) {
    console.error("Error: New password must be at least 6 characters.");
    process.exit(1);
  }

  const user = targetUsername
    ? await prisma.user.findUnique({ where: { username: targetUsername } })
    : await prisma.user.findFirst({
        where: { role: "Admin" },
        orderBy: { createdAt: "asc" },
      });

  if (!user) {
    if (targetUsername) {
      console.error(`Error: Admin user '${targetUsername}' not found.`);
    } else {
      console.error(
        "Error: No admin account found. Please initialize an admin account from the Web Dashboard first.",
      );
    }
    process.exit(1);
  }

  const passwordHash = hashPassword(newPassword);
  await prisma.user.update({
    where: { id: user.id },
    data: { passwordHash },
  });

  console.log(`Password successfully reset for user '${user.username}'.`);
}

main()
  .catch((err) => {
    console.error(
      "Failed to reset password:",
      err instanceof Error ? err.message : err,
    );
    process.exit(1);
  })
  .finally(async () => {
    await prisma.$disconnect();
  });
